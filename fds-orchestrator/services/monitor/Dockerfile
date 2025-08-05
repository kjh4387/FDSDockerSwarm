FROM python:3.9-slim

WORKDIR /app

# Copy requirements and install Python dependencies
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy monitor script
COPY monitor.py .

# Expose port for web interface
EXPOSE 8080

# Run monitor
CMD ["python", "-u", "monitor.py"]