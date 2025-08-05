import os
import sys
import time
import json
import shutil
import signal
import logging
import subprocess
from pathlib import Path
from datetime import datetime
from typing import Dict, Any, Optional

import redis
import psutil

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)

class FDSWorker:
    def __init__(self):
        self.config = {
            'redis_host': os.getenv('REDIS_HOST', 'localhost'),
            'redis_port': int(os.getenv('REDIS_PORT', 6379)),
            'calculating_dir': os.getenv('CALCULATING_DIR', '/mnt/smb/FDS_Calculating'),
            'result_dir': os.getenv('RESULT_DIR', '/mnt/smb/FDS_Result'),
            'worker_id': f"worker_{os.getenv('HOSTNAME', 'unknown')}_{os.getpid()}"
        }
        
        # Connect to Redis
        self.redis_client = redis.Redis(
            host=self.config['redis_host'],
            port=self.config['redis_port'],
            decode_responses=True
        )
        
        self.current_job = None
        self.fds_process = None
        
        # Setup signal handlers
        signal.signal(signal.SIGTERM, self.handle_shutdown)
        signal.signal(signal.SIGINT, self.handle_shutdown)

    def handle_shutdown(self, signum, frame):
        """Gracefully handle shutdown signals"""
        logger.info("Received shutdown signal")
        if self.fds_process and self.fds_process.poll() is None:
            logger.info("Terminating FDS process")
            self.fds_process.terminate()
            time.sleep(5)
            if self.fds_process.poll() is None:
                self.fds_process.kill()
        sys.exit(0)

    def find_fds_file(self, project_path: str) -> Optional[str]:
        """Find the main FDS file in project directory"""
        fds_files = list(Path(project_path).glob("*.fds"))
        if not fds_files:
            return None
        
        # If multiple files, try to find the main one
        # Usually the one without "_mesh" or similar suffixes
        main_files = [f for f in fds_files if "_mesh" not in f.stem.lower()]
        
        if main_files:
            return str(main_files[0])
        return str(fds_files[0])

    def run_fds(self, fds_file: str, working_dir: str) -> bool:
        """Run FDS simulation"""
        try:
            # Change to project directory
            original_dir = os.getcwd()
            os.chdir(working_dir)
            
            # Prepare FDS command - works for both Linux and Windows
            fds_executable = os.getenv('FDS_EXECUTABLE', 'fds')  # 'fds' for Linux, 'fds.exe' for Windows
            fds_path = os.getenv('FDS_PATH', '')
            
            if fds_path:
                fds_command = os.path.join(fds_path, fds_executable)
            else:
                fds_command = fds_executable
            
            # Build command
            cmd = [fds_command, os.path.basename(fds_file)]
            
            logger.info(f"Starting FDS: {' '.join(cmd)}")
            
            # Run FDS (shell=False for better cross-platform compatibility)
            self.fds_process = subprocess.Popen(
                cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                universal_newlines=True,
                shell=False
            )
            
            # Monitor process
            while True:
                return_code = self.fds_process.poll()
                
                if return_code is not None:
                    # Process finished
                    stdout, stderr = self.fds_process.communicate()
                    
                    if return_code == 0:
                        logger.info("FDS completed successfully")
                        return True
                    else:
                        logger.error(f"FDS failed with code {return_code}")
                        logger.error(f"STDERR: {stderr}")
                        return False
                
                # Update heartbeat
                if self.current_job:
                    self.update_job_heartbeat()
                
                time.sleep(30)  # Check every 30 seconds
                
        except Exception as e:
            logger.error(f"Error running FDS: {e}")
            return False
        finally:
            os.chdir(original_dir)
            self.fds_process = None

    def update_job_heartbeat(self):
        """Update job heartbeat in Redis"""
        if self.current_job:
            job_data = self.current_job.copy()
            job_data['last_heartbeat'] = datetime.utcnow().isoformat()
            job_data['worker_id'] = self.config['worker_id']
            
            # Get system stats
            job_data['worker_stats'] = {
                'cpu_percent': psutil.cpu_percent(interval=1),
                'memory_percent': psutil.virtual_memory().percent
            }
            
            self.redis_client.hset(
                "fds_jobs", 
                job_data['job_id'], 
                json.dumps(job_data)
            )

    def process_job(self, job_data: Dict[str, Any]) -> bool:
        """Process a single FDS job"""
        job_id = job_data['job_id']
        project_name = job_data['project_name']
        calculating_path = job_data['calculating_path']
        
        logger.info(f"Processing job {job_id}")
        
        # Update job status
        job_data['status'] = 'running'
        job_data['started_at'] = datetime.utcnow().isoformat()
        job_data['worker_id'] = self.config['worker_id']
        self.redis_client.hset("fds_jobs", job_id, json.dumps(job_data))
        
        # Find FDS file
        fds_file = self.find_fds_file(calculating_path)
        if not fds_file:
            logger.error(f"No FDS file found in {calculating_path}")
            return False
        
        # Run FDS
        success = self.run_fds(fds_file, calculating_path)
        
        if success:
            # Move to result directory
            result_path = os.path.join(self.config['result_dir'], project_name)
            
            try:
                logger.info(f"Moving results to {result_path}")
                shutil.move(calculating_path, result_path)
                
                # Update job status
                job_data['status'] = 'completed'
                job_data['completed_at'] = datetime.utcnow().isoformat()
                job_data['result_path'] = result_path
                
            except Exception as e:
                logger.error(f"Error moving results: {e}")
                job_data['status'] = 'failed'
                job_data['error'] = str(e)
                success = False
        else:
            job_data['status'] = 'failed'
            job_data['failed_at'] = datetime.utcnow().isoformat()
            
            # For pilot version: no automatic retry, just mark as failed
            # Failed jobs remain in Calculating folder for manual inspection
        
        # Update final job status
        self.redis_client.hset("fds_jobs", job_id, json.dumps(job_data))
        
        return success

    def run(self):
        """Main worker loop"""
        logger.info(f"Worker {self.config['worker_id']} started")
        
        while True:
            try:
                # Send heartbeat
                self.redis_client.setex(
                    f"worker_heartbeat:{self.config['worker_id']}", 
                    60, 
                    json.dumps({
                        'timestamp': datetime.utcnow().isoformat(),
                        'status': 'idle' if not self.current_job else 'busy'
                    })
                )
                
                # Try to get a job from queue (blocking pop with timeout)
                result = self.redis_client.brpop("fds_job_queue", timeout=30)
                
                if result:
                    _, job_json = result
                    job_data = json.loads(job_json)
                    
                    self.current_job = job_data
                    
                    # Process the job
                    try:
                        self.process_job(job_data)
                    except Exception as e:
                        logger.error(f"Error processing job: {e}")
                        # Update job status to failed
                        job_data['status'] = 'failed'
                        job_data['error'] = str(e)
                        self.redis_client.hset(
                            "fds_jobs", 
                            job_data['job_id'], 
                            json.dumps(job_data)
                        )
                    finally:
                        self.current_job = None
                        
            except redis.ConnectionError:
                logger.error("Lost connection to Redis, retrying...")
                time.sleep(5)
            except Exception as e:
                logger.error(f"Unexpected error: {e}")
                time.sleep(5)

def main():
    logger.info("Starting FDS Worker Service")
    
    # Wait for Redis to be ready
    while True:
        try:
            worker = FDSWorker()
            break
        except redis.ConnectionError:
            logger.info("Waiting for Redis...")
            time.sleep(5)
    
    worker.run()

if __name__ == "__main__":
    main()