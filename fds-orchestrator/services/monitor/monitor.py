import os
import json
import time
import logging
from datetime import datetime, timedelta
from typing import Dict, List, Any

import redis
from flask import Flask, render_template, jsonify, request
from flask_cors import CORS

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)

app = Flask(__name__)
CORS(app)

# Redis connection
redis_client = None

def get_redis_client():
    global redis_client
    if not redis_client:
        redis_client = redis.Redis(
            host=os.getenv('REDIS_HOST', 'localhost'),
            port=int(os.getenv('REDIS_PORT', 6379)),
            decode_responses=True
        )
    return redis_client

def get_system_status() -> Dict[str, Any]:
    """Get overall system status"""
    r = get_redis_client()
    
    status = {
        'scheduler': False,
        'workers': [],
        'jobs': {
            'queued': 0,
            'running': 0,
            'completed': 0,
            'failed': 0
        }
    }
    
    try:
        # Check scheduler status
        scheduler_hb = r.get('scheduler_heartbeat')
        status['scheduler'] = scheduler_hb is not None
        
        # Check worker status
        worker_keys = r.keys('worker_heartbeat:*')
        for key in worker_keys:
            hb_data = r.get(key)
            if hb_data:
                worker_data = json.loads(hb_data)
                worker_data['id'] = key.split(':')[1]
                # Check if heartbeat is recent (within last 90 seconds)
                hb_time = datetime.fromisoformat(worker_data['timestamp'])
                if datetime.utcnow() - hb_time < timedelta(seconds=90):
                    status['workers'].append(worker_data)
        
        # Get job statistics
        all_jobs = r.hgetall('fds_jobs')
        for job_json in all_jobs.values():
            job = json.loads(job_json)
            job_status = job.get('status', 'unknown')
            if job_status in status['jobs']:
                status['jobs'][job_status] += 1
        
        # Count queued jobs
        status['jobs']['queued'] = r.llen('fds_job_queue')
        
    except Exception as e:
        logger.error(f"Error getting system status: {e}")
    
    return status

def get_recent_jobs(limit: int = 20) -> List[Dict[str, Any]]:
    """Get recent jobs with their status"""
    r = get_redis_client()
    jobs = []
    
    try:
        all_jobs = r.hgetall('fds_jobs')
        for job_id, job_json in all_jobs.items():
            job = json.loads(job_json)
            jobs.append(job)
        
        # Sort by creation time (newest first)
        jobs.sort(key=lambda x: x.get('created_at', ''), reverse=True)
        
        # Limit results
        jobs = jobs[:limit]
        
    except Exception as e:
        logger.error(f"Error getting recent jobs: {e}")
    
    return jobs

@app.route('/')
def index():
    """Main dashboard page"""
    return render_template('dashboard.html')

@app.route('/api/status')
def api_status():
    """API endpoint for system status"""
    return jsonify(get_system_status())

@app.route('/api/jobs')
def api_jobs():
    """API endpoint for recent jobs"""
    limit = int(request.args.get('limit', 20))
    return jsonify(get_recent_jobs(limit))

@app.route('/api/job/<job_id>')
def api_job_detail(job_id):
    """API endpoint for job details"""
    r = get_redis_client()
    job_json = r.hget('fds_jobs', job_id)
    
    if job_json:
        return jsonify(json.loads(job_json))
    else:
        return jsonify({'error': 'Job not found'}), 404

@app.template_filter('format_datetime')
def format_datetime(value):
    """Format ISO datetime string"""
    if not value:
        return ''
    try:
        dt = datetime.fromisoformat(value)
        return dt.strftime('%Y-%m-%d %H:%M:%S')
    except:
        return value

@app.template_filter('duration')
def duration_filter(start, end):
    """Calculate duration between two ISO datetime strings"""
    if not start or not end:
        return ''
    try:
        start_dt = datetime.fromisoformat(start)
        end_dt = datetime.fromisoformat(end)
        delta = end_dt - start_dt
        
        hours = delta.total_seconds() // 3600
        minutes = (delta.total_seconds() % 3600) // 60
        
        return f"{int(hours)}h {int(minutes)}m"
    except:
        return ''

# Create a simple HTML template inline (in production, use separate template files)
app.jinja_env.globals.update(get_system_status=get_system_status, get_recent_jobs=get_recent_jobs)

# Create inline HTML template
DASHBOARD_HTML = '''
<!DOCTYPE html>
<html>
<head>
    <title>FDS Orchestrator Dashboard</title>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
        body {
            font-family: Arial, sans-serif;
            margin: 0;
            padding: 20px;
            background-color: #f5f5f5;
        }
        .container {
            max-width: 1200px;
            margin: 0 auto;
        }
        .header {
            background-color: #2c3e50;
            color: white;
            padding: 20px;
            border-radius: 5px;
            margin-bottom: 20px;
        }
        .status-grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(250px, 1fr));
            gap: 20px;
            margin-bottom: 30px;
        }
        .status-card {
            background: white;
            padding: 20px;
            border-radius: 5px;
            box-shadow: 0 2px 4px rgba(0,0,0,0.1);
        }
        .status-card h3 {
            margin-top: 0;
            color: #2c3e50;
        }
        .status-indicator {
            display: inline-block;
            width: 12px;
            height: 12px;
            border-radius: 50%;
            margin-right: 8px;
        }
        .status-active { background-color: #27ae60; }
        .status-inactive { background-color: #e74c3c; }
        .status-idle { background-color: #95a5a6; }
        .jobs-table {
            background: white;
            border-radius: 5px;
            overflow: hidden;
            box-shadow: 0 2px 4px rgba(0,0,0,0.1);
        }
        table {
            width: 100%;
            border-collapse: collapse;
        }
        th, td {
            padding: 12px;
            text-align: left;
            border-bottom: 1px solid #ddd;
        }
        th {
            background-color: #34495e;
            color: white;
        }
        .status-badge {
            padding: 4px 8px;
            border-radius: 3px;
            font-size: 12px;
            font-weight: bold;
        }
        .status-queued { background-color: #3498db; color: white; }
        .status-running { background-color: #f39c12; color: white; }
        .status-completed { background-color: #27ae60; color: white; }
        .status-failed { background-color: #e74c3c; color: white; }
    </style>
    <script>
        function refreshData() {
            fetch('/api/status')
                .then(response => response.json())
                .then(data => {
                    // Update system status
                    document.getElementById('scheduler-status').className = 
                        'status-indicator status-' + (data.scheduler ? 'active' : 'inactive');
                    document.getElementById('worker-count').textContent = data.workers.length;
                    document.getElementById('jobs-queued').textContent = data.jobs.queued;
                    document.getElementById('jobs-running').textContent = data.jobs.running;
                    document.getElementById('jobs-completed').textContent = data.jobs.completed;
                    document.getElementById('jobs-failed').textContent = data.jobs.failed;
                });
            
            fetch('/api/jobs?limit=10')
                .then(response => response.json())
                .then(jobs => {
                    const tbody = document.getElementById('jobs-tbody');
                    tbody.innerHTML = jobs.map(job => `
                        <tr>
                            <td>${job.project_name}</td>
                            <td><span class="status-badge status-${job.status}">${job.status.toUpperCase()}</span></td>
                            <td>${job.created_at ? new Date(job.created_at).toLocaleString() : '-'}</td>
                            <td>${job.worker_id || '-'}</td>
                            <td>${job.started_at && job.completed_at ? 
                                calculateDuration(job.started_at, job.completed_at) : '-'}</td>
                        </tr>
                    `).join('');
                });
        }
        
        function calculateDuration(start, end) {
            const diff = new Date(end) - new Date(start);
            const hours = Math.floor(diff / 3600000);
            const minutes = Math.floor((diff % 3600000) / 60000);
            return `${hours}h ${minutes}m`;
        }
        
        // Refresh every 5 seconds
        setInterval(refreshData, 5000);
        refreshData();
    </script>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>FDS Orchestrator Dashboard</h1>
            <p>Real-time monitoring of FDS simulation jobs</p>
        </div>
        
        <div class="status-grid">
            <div class="status-card">
                <h3>Scheduler</h3>
                <p><span id="scheduler-status" class="status-indicator"></span> 
                   <span id="scheduler-text">Active</span></p>
            </div>
            
            <div class="status-card">
                <h3>Workers</h3>
                <p>Active: <strong id="worker-count">0</strong></p>
            </div>
            
            <div class="status-card">
                <h3>Jobs</h3>
                <p>Queued: <strong id="jobs-queued">0</strong></p>
                <p>Running: <strong id="jobs-running">0</strong></p>
                <p>Completed: <strong id="jobs-completed">0</strong></p>
                <p>Failed: <strong id="jobs-failed">0</strong></p>
            </div>
        </div>
        
        <div class="jobs-table">
            <table>
                <thead>
                    <tr>
                        <th>Project Name</th>
                        <th>Status</th>
                        <th>Created</th>
                        <th>Worker</th>
                        <th>Duration</th>
                    </tr>
                </thead>
                <tbody id="jobs-tbody">
                    <tr><td colspan="5">Loading...</td></tr>
                </tbody>
            </table>
        </div>
    </div>
</body>
</html>
'''

@app.route('/')
def index():
    """Main dashboard page"""
    return DASHBOARD_HTML

def main():
    logger.info("Starting FDS Monitor Service")
    
    # Wait for Redis to be ready
    while True:
        try:
            r = get_redis_client()
            r.ping()
            break
        except redis.ConnectionError:
            logger.info("Waiting for Redis...")
            time.sleep(5)
    
    # Run Flask app
    app.run(host='0.0.0.0', port=8080, debug=False)

if __name__ == "__main__":
    main()