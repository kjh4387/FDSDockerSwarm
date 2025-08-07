#!/bin/bash

# Resource Monitoring Script for FDS Workers
# Shows CPU, Memory, and I/O usage with priority information

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Function to get container stats
get_container_stats() {
    echo -e "${GREEN}=== FDS Worker Resource Usage ===${NC}"
    echo ""
    
    # Get all worker containers
    WORKERS=$(docker ps --filter "name=fds-orchestrator_worker" --format "{{.ID}}")
    
    if [ -z "$WORKERS" ]; then
        echo -e "${YELLOW}No worker containers found${NC}"
        return
    fi
    
    for CONTAINER in $WORKERS; do
        echo -e "${BLUE}Container: $(docker ps --filter "id=$CONTAINER" --format "{{.Names}}")${NC}"
        
        # Get container stats
        STATS=$(docker stats --no-stream --format "table {{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.NetIO}}\t{{.BlockIO}}" $CONTAINER | tail -n 1)
        echo "Resource Usage:"
        echo "  CPU:     $(echo $STATS | awk '{print $1}')"
        echo "  Memory:  $(echo $STATS | awk '{print $2, $3, $4}')"
        echo "  Network: $(echo $STATS | awk '{print $5, $6}')"
        echo "  Disk:    $(echo $STATS | awk '{print $7, $8}')"
        
        # Get process priority inside container
        echo ""
        echo "Process Priority:"
        docker exec $CONTAINER sh -c 'ps aux | grep -E "(fds|python)" | grep -v grep' 2>/dev/null | while read line; do
            PID=$(echo $line | awk '{print $2}')
            CMD=$(echo $line | awk '{for(i=11;i<=NF;i++) printf "%s ", $i; print ""}')
            if [ ! -z "$PID" ]; then
                NICE=$(docker exec $CONTAINER sh -c "cat /proc/$PID/stat 2>/dev/null" | awk '{print $19}')
                if [ ! -z "$NICE" ]; then
                    echo "  PID $PID (nice: $NICE): $CMD"
                fi
            fi
        done
        
        echo ""
    done
}

# Function to get system impact
get_system_impact() {
    echo -e "${GREEN}=== System Impact Analysis ===${NC}"
    echo ""
    
    # Overall CPU usage
    echo "System CPU Usage:"
    top -bn1 | head -5 | tail -4
    
    echo ""
    echo "Load Average:"
    uptime
    
    echo ""
    echo "Memory Usage:"
    free -h
    
    echo ""
    echo "Top Processes by CPU:"
    ps aux --sort=-%cpu | head -6 | tail -5
    
    echo ""
    echo "Docker Service CPU Shares:"
    for SERVICE in scheduler worker monitor; do
        CONTAINER=$(docker ps --filter "name=fds-orchestrator_$SERVICE" -q | head -1)
        if [ ! -z "$CONTAINER" ]; then
            SHARES=$(docker inspect $CONTAINER --format '{{.HostConfig.CpuShares}}')
            echo "  $SERVICE: $SHARES ($([ $SHARES -eq 0 ] && echo "default: 1024" || echo $SHARES))"
        fi
    done
}

# Function to monitor in real-time
monitor_realtime() {
    while true; do
        clear
        date
        echo ""
        get_container_stats
        echo ""
        get_system_impact
        echo ""
        echo -e "${YELLOW}Press Ctrl+C to exit${NC}"
        sleep 5
    done
}

# Function to check nice levels
check_nice_levels() {
    echo -e "${GREEN}=== Process Nice Levels ===${NC}"
    echo ""
    
    # Find all FDS-related processes
    echo "FDS Worker Processes:"
    ps aux | grep -E "(fds|worker\.py)" | grep -v grep | while read line; do
        PID=$(echo $line | awk '{print $2}')
        NICE=$(ps -o nice= -p $PID 2>/dev/null)
        CMD=$(echo $line | awk '{for(i=11;i<=NF;i++) printf "%s ", $i; print ""}')
        if [ ! -z "$NICE" ]; then
            echo "  PID $PID (nice: $NICE): $CMD"
        fi
    done
    
    echo ""
    echo "System Processes (for comparison):"
    ps aux --sort=-%cpu | head -6 | tail -5 | while read line; do
        PID=$(echo $line | awk '{print $2}')
        NICE=$(ps -o nice= -p $PID 2>/dev/null)
        CMD=$(echo $line | awk '{print $11}')
        if [ ! -z "$NICE" ]; then
            echo "  PID $PID (nice: $NICE): $CMD"
        fi
    done
}

# Main menu
case ${1:-monitor} in
    monitor)
        monitor_realtime
        ;;
    stats)
        get_container_stats
        echo ""
        get_system_impact
        ;;
    nice)
        check_nice_levels
        ;;
    *)
        echo "Usage: $0 [monitor|stats|nice]"
        echo ""
        echo "Commands:"
        echo "  monitor - Real-time monitoring (default)"
        echo "  stats   - One-time statistics"
        echo "  nice    - Check process nice levels"
        exit 1
        ;;
esac