import os
import sys
import time
import json
import shutil
import logging
from pathlib import Path
from datetime import datetime, timedelta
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
            'smb_password': os.getenv('SMB_PASSWORD', ''),
        }
        
        # Connect to Redis
        self.redis_client = redis.Redis(
            host=self.config['redis_host'],
            port=self.config['redis_port'],
            decode_responses=True
        )
        
        # Track processed projects to avoid duplicates
        self.processed_projects = set()
    
    def get_secret(self, key):
        """Read secret from Docker secret file or environment variable"""
        secret_file = os.getenv(f'{key}_FILE')
        if secret_file and os.path.exists(secret_file):
            with open(secret_file, 'r') as f:
                return f.read().strip()
        return os.getenv(key, '')
        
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
    
    def cleanup_stale_workers(self):
        """Remove stale worker entries from Redis"""
        try:
            # Get all worker heartbeat keys
            worker_keys = self.redis_client.keys('worker_heartbeat:*')
            stale_workers = []
            
            for key in worker_keys:
                hb_data = self.redis_client.get(key)
                if hb_data:
                    worker_data = json.loads(hb_data)
                    worker_id = key.split(':')[1]
                    
                    # Check if heartbeat is stale (older than 90 seconds)
                    hb_time = datetime.fromisoformat(worker_data['timestamp'])
                    if (datetime.utcnow() - hb_time).total_seconds() > 90:
                        stale_workers.append(worker_id)
                        # Remove stale worker heartbeat
                        self.redis_client.delete(key)
                        logger.info(f"Removed stale worker: {worker_id}")
            
            return stale_workers
        except Exception as e:
            logger.error(f"Error cleaning up stale workers: {e}")
            return []
    
    def cleanup_abandoned_jobs(self):
        """Clean up abandoned jobs (running jobs with stale workers)"""
        try:
            # Get stale workers first
            stale_workers = self.cleanup_stale_workers()
            
            # Get all jobs
            all_jobs = self.redis_client.hgetall('fds_jobs')
            abandoned_count = 0
            
            for job_id, job_json in all_jobs.items():
                job = json.loads(job_json)
                
                # Check if job is running but worker is stale
                if job.get('status') == 'running':
                    worker_id = job.get('worker_id')
                    
                    # Check if worker is stale or doesn't exist
                    worker_hb = self.redis_client.get(f'worker_heartbeat:{worker_id}')
                    if not worker_hb or worker_id in stale_workers:
                        # Mark job as failed
                        job['status'] = 'abandoned'
                        job['abandoned_at'] = datetime.utcnow().isoformat()
                        job['error'] = f'Worker {worker_id} became unresponsive'
                        
                        # Check if job should be retried
                        retries = job.get('retries', 0)
                        if retries < 2:  # Allow up to 2 retries
                            # Requeue the job
                            job['status'] = 'queued'
                            job['retries'] = retries + 1
                            job['requeued_at'] = datetime.utcnow().isoformat()
                            self.redis_client.lpush('fds_job_queue', json.dumps(job))
                            logger.info(f"Requeued abandoned job {job_id} (retry {retries + 1})")
                        else:
                            # Mark as permanently failed
                            job['status'] = 'failed'
                            logger.warning(f"Job {job_id} permanently failed after {retries} retries")
                        
                        # Update job in Redis
                        self.redis_client.hset('fds_jobs', job_id, json.dumps(job))
                        abandoned_count += 1
                
                # Check for jobs stuck in queued state for too long
                elif job.get('status') == 'queued':
                    created_at = job.get('created_at')
                    if created_at:
                        created_time = datetime.fromisoformat(created_at)
                        if (datetime.utcnow() - created_time).total_seconds() > 3600:  # 1 hour
                            # Check if job is still in queue
                            queue_length = self.redis_client.llen('fds_job_queue')
                            if queue_length == 0:
                                # Job is not in queue but marked as queued - fix status
                                job['status'] = 'lost'
                                job['error'] = 'Job was lost from queue'
                                self.redis_client.hset('fds_jobs', job_id, json.dumps(job))
                                logger.warning(f"Marked lost job {job_id}")
            
            if abandoned_count > 0:
                logger.info(f"Cleaned up {abandoned_count} abandoned jobs")
            
            return abandoned_count
        except Exception as e:
            logger.error(f"Error cleaning up abandoned jobs: {e}")
            return 0
    
    def cleanup_deleted_projects(self):
        """Clean up jobs for projects that have been deleted from filesystem"""
        try:
            all_jobs = self.redis_client.hgetall('fds_jobs')
            deleted_count = 0
            
            for job_id, job_json in all_jobs.items():
                job = json.loads(job_json)
                
                # Check jobs that are running or queued
                if job.get('status') in ['running', 'queued']:
                    # Check if the calculating directory still exists
                    calculating_path = job.get('calculating_path')
                    if calculating_path and not Path(calculating_path).exists():
                        # Directory has been deleted
                        job['status'] = 'deleted'
                        job['deleted_at'] = datetime.utcnow().isoformat()
                        job['error'] = 'Project directory was deleted by user'
                        
                        # If job was queued, remove from queue
                        if job.get('status') == 'queued':
                            # Try to remove from queue
                            queue_items = []
                            while True:
                                item = self.redis_client.rpop('fds_job_queue')
                                if not item:
                                    break
                                item_job = json.loads(item)
                                if item_job['job_id'] != job_id:
                                    queue_items.append(item)
                            
                            # Re-add non-deleted items to queue
                            for item in reversed(queue_items):
                                self.redis_client.lpush('fds_job_queue', item)
                        
                        # Update job in Redis
                        self.redis_client.hset('fds_jobs', job_id, json.dumps(job))
                        logger.warning(f"Marked job {job_id} as deleted - directory not found: {calculating_path}")
                        deleted_count += 1
                
                # Also check completed jobs for missing result directories
                elif job.get('status') == 'completed':
                    result_path = job.get('result_path')
                    if result_path and not Path(result_path).exists():
                        # Result directory has been deleted
                        job['status'] = 'deleted'
                        job['deleted_at'] = datetime.utcnow().isoformat()
                        job['error'] = 'Result directory was deleted by user'
                        self.redis_client.hset('fds_jobs', job_id, json.dumps(job))
                        logger.warning(f"Marked completed job {job_id} as deleted - result not found: {result_path}")
                        deleted_count += 1
            
            if deleted_count > 0:
                logger.info(f"Marked {deleted_count} jobs as deleted due to missing directories")
            
            return deleted_count
        except Exception as e:
            logger.error(f"Error cleaning up deleted projects: {e}")
            return 0
    
    def cleanup_old_jobs(self, days_to_keep=7):
        """Remove old completed/failed jobs from Redis"""
        try:
            all_jobs = self.redis_client.hgetall('fds_jobs')
            removed_count = 0
            cutoff_time = datetime.utcnow() - timedelta(days=days_to_keep)
            
            for job_id, job_json in all_jobs.items():
                job = json.loads(job_json)
                
                # Clean up completed, failed, or deleted jobs
                if job.get('status') in ['completed', 'failed', 'deleted']:
                    # Check completion/failure/deletion time
                    timestamp = job.get('completed_at') or job.get('failed_at') or job.get('deleted_at')
                    if timestamp:
                        job_time = datetime.fromisoformat(timestamp)
                        if job_time < cutoff_time:
                            # Remove old job
                            self.redis_client.hdel('fds_jobs', job_id)
                            # Also remove from progress tracking
                            self.redis_client.hdel('job_progress', job_id)
                            removed_count += 1
            
            if removed_count > 0:
                logger.info(f"Removed {removed_count} old jobs (older than {days_to_keep} days)")
            
            return removed_count
        except Exception as e:
            logger.error(f"Error cleaning up old jobs: {e}")
            return 0
    
    def run(self):
        """Main scheduler loop"""
        logger.info("FDS Scheduler started")
        logger.info(f"Monitoring directory: {self.config['input_dir']}")
        logger.info(f"Poll interval: {self.config['poll_interval']} seconds")
        
        cleanup_counter = 0
        
        while True:
            try:
                # Update heartbeat
                self.update_heartbeat()
                
                # Scan for new projects
                self.scan_input_directory()
                
                # Perform cleanup tasks every 5 iterations (2.5 minutes with 30s interval)
                cleanup_counter += 1
                if cleanup_counter >= 5:
                    logger.info("Running cleanup tasks...")
                    # Clean up abandoned jobs
                    abandoned = self.cleanup_abandoned_jobs()
                    # Clean up deleted projects
                    deleted = self.cleanup_deleted_projects()
                    # Clean up old jobs (older than 7 days)
                    removed = self.cleanup_old_jobs(days_to_keep=7)
                    
                    if abandoned > 0 or deleted > 0 or removed > 0:
                        logger.info(f"Cleanup complete: {abandoned} abandoned, {deleted} deleted, {removed} old jobs")
                    
                    cleanup_counter = 0
                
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
            scheduler.redis_client.ping()  # Use correct attribute name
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