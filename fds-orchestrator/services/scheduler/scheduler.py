import os
import sys
import time
import json
import shutil
import logging
from pathlib import Path
from datetime import datetime
from typing import Dict, List, Optional
import uuid

import redis

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)

class FDSScheduler:
    def __init__(self):
        self.config = {
            'redis_host': os.getenv('REDIS_HOST', 'localhost'),
            'redis_port': int(os.getenv('REDIS_PORT', 6379)),
            'input_dir': os.getenv('INPUT_DIR', '/mnt/smb/FDS_Input'),
            'calculating_dir': os.getenv('CALCULATING_DIR', '/mnt/smb/FDS_Calculating'),
            'poll_interval': int(os.getenv('POLL_INTERVAL', 30)),  # seconds
            'smb_password': self.get_secret('SMB_PASSWORD'),
        }
    
    def get_secret(self, key):
        """Read secret from Docker secret file or environment variable"""
        secret_file = os.getenv(f'{key}_FILE')
        if secret_file and os.path.exists(secret_file):
            with open(secret_file, 'r') as f:
                return f.read().strip()
        return os.getenv(key, '')
        
        # Connect to Redis
        self.redis_client = redis.Redis(
            host=self.config['redis_host'],
            port=self.config['redis_port'],
            decode_responses=True
        )
        
        # Track processed projects to avoid duplicates
        self.processed_projects = set()
        
    def is_project_complete(self, project_path: Path) -> bool:
        """Check if a project directory is complete and ready for processing"""
        # Simple check: directory exists and contains at least one .fds file
        if not project_path.is_dir():
            return False
            
        fds_files = list(project_path.glob('*.fds'))
        if not fds_files:
            return False
            
        # Check if directory has been modified recently (wait for file copy to complete)
        # If no changes in last 5 seconds, consider it complete
        try:
            latest_mtime = max(
                os.path.getmtime(f) for f in project_path.rglob('*') if f.is_file()
            )
            if time.time() - latest_mtime < 5:
                return False
        except Exception as e:
            logger.warning(f"Error checking modification time: {e}")
            return False
            
        return True
    
    def move_to_calculating(self, project_path: Path) -> Optional[Path]:
        """Move project from Input to Calculating directory"""
        project_name = project_path.name
        calculating_path = Path(self.config['calculating_dir']) / project_name
        
        # Handle duplicate names by adding timestamp
        if calculating_path.exists():
            timestamp = datetime.now().strftime('%Y%m%d_%H%M%S')
            project_name = f"{project_name}_{timestamp}"
            calculating_path = Path(self.config['calculating_dir']) / project_name
        
        try:
            logger.info(f"Moving project {project_path} to {calculating_path}")
            shutil.move(str(project_path), str(calculating_path))
            return calculating_path
        except Exception as e:
            logger.error(f"Error moving project: {e}")
            return None
    
    def create_job(self, project_name: str, calculating_path: Path) -> Dict:
        """Create a job object for the queue"""
        job_id = str(uuid.uuid4())
        
        job = {
            'job_id': job_id,
            'project_name': project_name,
            'calculating_path': str(calculating_path),
            'status': 'queued',
            'created_at': datetime.utcnow().isoformat(),
            'retries': 0
        }
        
        return job
    
    def queue_job(self, job: Dict):
        """Add job to Redis queue"""
        try:
            # Add to queue
            self.redis_client.lpush('fds_job_queue', json.dumps(job))
            
            # Store job data
            self.redis_client.hset('fds_jobs', job['job_id'], json.dumps(job))
            
            logger.info(f"Queued job {job['job_id']} for project {job['project_name']}")
            
        except Exception as e:
            logger.error(f"Error queuing job: {e}")
    
    def scan_input_directory(self):
        """Scan input directory for new projects"""
        input_path = Path(self.config['input_dir'])
        
        if not input_path.exists():
            logger.error(f"Input directory does not exist: {input_path}")
            return
        
        try:
            # Get all subdirectories in input folder
            for project_path in input_path.iterdir():
                if not project_path.is_dir():
                    continue
                
                # Skip if already processed
                if project_path.name in self.processed_projects:
                    continue
                
                # Check if project is complete
                if not self.is_project_complete(project_path):
                    logger.debug(f"Project {project_path.name} is not complete yet")
                    continue
                
                logger.info(f"Found new project: {project_path.name}")
                
                # Move to calculating directory
                calculating_path = self.move_to_calculating(project_path)
                if not calculating_path:
                    continue
                
                # Create and queue job
                job = self.create_job(project_path.name, calculating_path)
                self.queue_job(job)
                
                # Mark as processed
                self.processed_projects.add(project_path.name)
                
        except Exception as e:
            logger.error(f"Error scanning input directory: {e}")
    
    def update_heartbeat(self):
        """Update scheduler heartbeat in Redis"""
        try:
            heartbeat = {
                'timestamp': datetime.utcnow().isoformat(),
                'status': 'active',
                'processed_count': len(self.processed_projects)
            }
            self.redis_client.setex(
                'scheduler_heartbeat',
                60,  # Expire after 60 seconds
                json.dumps(heartbeat)
            )
        except Exception as e:
            logger.error(f"Error updating heartbeat: {e}")
    
    def run(self):
        """Main scheduler loop"""
        logger.info("FDS Scheduler started")
        logger.info(f"Monitoring directory: {self.config['input_dir']}")
        logger.info(f"Poll interval: {self.config['poll_interval']} seconds")
        
        while True:
            try:
                # Update heartbeat
                self.update_heartbeat()
                
                # Scan for new projects
                self.scan_input_directory()
                
                # Wait before next scan
                time.sleep(self.config['poll_interval'])
                
            except KeyboardInterrupt:
                logger.info("Scheduler stopped by user")
                break
            except Exception as e:
                logger.error(f"Unexpected error in scheduler loop: {e}")
                time.sleep(5)  # Brief pause before retry

def main():
    logger.info("Starting FDS Scheduler Service")
    
    # Wait for Redis to be ready
    while True:
        try:
            scheduler = FDSScheduler()
            scheduler.redis_client.ping()
            break
        except redis.ConnectionError:
            logger.info("Waiting for Redis...")
            time.sleep(5)
    
    # Create required directories if they don't exist
    for dir_key in ['input_dir', 'calculating_dir']:
        dir_path = Path(scheduler.config[dir_key])
        if not dir_path.exists():
            try:
                dir_path.mkdir(parents=True, exist_ok=True)
                logger.info(f"Created directory: {dir_path}")
            except Exception as e:
                logger.error(f"Could not create directory {dir_path}: {e}")
    
    # Run scheduler
    scheduler.run()

if __name__ == "__main__":
    main()