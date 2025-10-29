#!/bin/sh

# This script monitors system load and runs a stress command to add load
# if the current load is below the target environment variables.

# --- Configuration ---

# Read environment variables with sensible defaults
# Max targets
TARGET_MEM_PERCENT=${TARGET_MEM_PERCENT:-40}
TARGET_CPU_PERCENT=${TARGET_CPU_PERCENT:-40}
# Min targets for fluctuation (set to same as max to disable fluctuation)
MIN_MEM_PERCENT=${MIN_MEM_PERCENT:-20}
MIN_CPU_PERCENT=${MIN_CPU_PERCENT:-20}
# Check interval
CHECK_INTERVAL_SECONDS=${CHECK_INTERVAL_SECONDS:-300}

# --- Obfuscation ---
# To help hide the process, change STRESS_CMD to an inconspicuous name
# (e.g., "sys-updater", "kworker", "systemd-tasks").
STRESS_CMD="media_manager"
#
# You MUST also update your Dockerfile to rename the binary.
# Add this line to your Dockerfile after 'apk add ...':
# RUN mv /usr/bin/media_manager /usr/bin/sys-updater
# (Make sure the name matches STRESS_CMD exactly)
# ---------------------


echo "--- Load Generator Initializing ---"
echo "  Target CPU:    ${MIN_CPU_PERCENT}% to ${TARGET_CPU_PERCENT}%"
echo "  Target Memory: ${MIN_MEM_PERCENT}% to ${TARGET_MEM_PERCENT}%"
echo "  Check Interval: ${CHECK_INTERVAL_SECONDS}s"
echo "  Stress Command: ${STRESS_CMD}"
echo "-----------------------------------"

# Helper function to get CPU statistics (total jiffies, idle jiffies)
# from /proc/stat. This is more reliable and lightweight than 'top'.
get_cpu_stats() {
    # The 'cpu ' line aggregates all other 'cpuN' lines
    # Fields are: user, nice, system, idle, iowait, irq, softirq, steal, guest, guest_nice
    # We sum all fields for total, and take the 4th field (idle) for idle.
    grep 'cpu ' /proc/stat | awk '{print $2+$3+$4+$5+$6+$7+$8+$9+$10, $5}'
}

# Main monitoring loop
while true; do
    echo
    echo "--- New Check Cycle: $(date) ---"
    
    # ---------------------------------
    # 1. Calculate Fluctuating Targets
    # ---------------------------------
    
    # Calculate fluctuating CPU target for this cycle
    if [ "$MIN_CPU_PERCENT" -ge "$TARGET_CPU_PERCENT" ]; then
        CURRENT_TARGET_CPU=$TARGET_CPU_PERCENT
    else
        CPU_RANGE=$(($TARGET_CPU_PERCENT - $MIN_CPU_PERCENT + 1))
        CURRENT_TARGET_CPU=$(($RANDOM % $CPU_RANGE + $MIN_CPU_PERCENT))
    fi
    
    # Calculate fluctuating Memory target for this cycle
    if [ "$MIN_MEM_PERCENT" -ge "$TARGET_MEM_PERCENT" ]; then
        CURRENT_TARGET_MEM=$TARGET_MEM_PERCENT
    else
        MEM_RANGE=$(($TARGET_MEM_PERCENT - $MIN_MEM_PERCENT + 1))
        CURRENT_TARGET_MEM=$(($RANDOM % $MEM_RANGE + $MIN_MEM_PERCENT))
    fi
    
    echo "This Cycle's Fluctuating Target: CPU ${CURRENT_TARGET_CPU}%, Memory ${CURRENT_TARGET_MEM}%"

    # ---------------------------------
    # 2. Kill any previous stress load
    # ---------------------------------
    # This ensures we start fresh every cycle and don't stack loads.
    # We suppress errors in case no process is found.
    echo "Stopping any previous $STRESS_CMD processes..."
    pkill $STRESS_CMD 2>/dev/null
    # Give a moment for processes to terminate
    sleep 2
    
    # ---------------------------------
    # 3. Get Current Memory Usage
    # ---------------------------------
    # We use 'free' and calculate usage as: (total - available) / total
    # 'available' is the important metric, as it's what's truly free for new apps.
    # 'free' output is in KiB.
    ACTUAL_MEM_PERCENT=$(free | awk '/^Mem:/ {printf "%.0f", ($2 - $7) * 100 / $2}')
    echo "Current Memory Usage: ${ACTUAL_MEM_PERCENT}%"

    # ---------------------------------
    # 4. Get Current CPU Usage
    # ---------------------------------
    # We read /proc/stat twice, 1 second apart, to get a differential.
    # This gives an accurate snapshot of current CPU usage.
    STATS_1=$(get_cpu_stats)
    TOTAL_1=$(echo $STATS_1 | awk '{print $1}')
    IDLE_1=$(echo $STATS_1 | awk '{print $2}')
    
    sleep 1 # Wait 1 second
    
    STATS_2=$(get_cpu_stats)
    TOTAL_2=$(echo $STATS_2 | awk '{print $1}')
    IDLE_2=$(echo $STATS_2 | awk '{print $2}')

    TOTAL_DIFF=$(($TOTAL_2 - $TOTAL_1))
    IDLE_DIFF=$(($IDLE_2 - $IDLE_1))

    if [ "$TOTAL_DIFF" -eq 0 ]; then
        # Avoid division by zero, though this is highly unlikely
        ACTUAL_CPU_PERCENT=0
    else
        # Calculate usage: (total_time - idle_time) / total_time * 100
        ACTUAL_CPU_PERCENT=$((100 * (TOTAL_DIFF - IDLE_DIFF) / TOTAL_DIFF))
    fi
    echo "Current CPU Usage: ${ACTUAL_CPU_PERCENT}%"

    # ---------------------------------
    # 5. Decide What Load to Add
    # ---------------------------------
    
    CPU_LOAD_CMD=""
    MEM_LOAD_CMD=""

    # Check CPU
    if [ "$ACTUAL_CPU_PERCENT" -lt "$CURRENT_TARGET_CPU" ]; then
        echo "INFO: CPU load (${ACTUAL_CPU_PERCENT}%) is below fluctuating target (${CURRENT_TARGET_CPU}%). Adding load."
        # --cpu 0: use all available CPUs
        # --cpu-load: attempt to load each CPU to this percentage
        CPU_LOAD_CMD="--cpu 0 --cpu-load ${CURRENT_TARGET_CPU}"
    else
        echo "INFO: CPU load (${ACTUAL_CPU_PERCENT}%) is at or above target."
    fi

    # Check Memory
    if [ "$ACTUAL_MEM_PERCENT" -lt "$CURRENT_TARGET_MEM" ]; then
        echo "INFO: Memory load (${ACTUAL_MEM_PERCENT}%) is below fluctuating target (${CURRENT_TARGET_MEM}%). Adding load."
        # --vm 1: one memory worker
        # --vm-bytes: allocate this percentage of *available* memory
        # --vm-keep: keep the memory allocated (don't free and re-alloc)
        MEM_LOAD_CMD="--vm 1 --vm-bytes ${CURRENT_TARGET_MEM}% --vm-keep"
    else
        echo "INFO: Memory load (${ACTUAL_MEM_PERCENT}%) is at or above target."
    fi

    # ---------------------------------
    # 6. Run Load Generator (if needed)
    # ---------------------------------
    
    # We subtract the 3 seconds we already slept (2 for pkill, 1 for CPU check)
    # from the total interval to get the correct duration for media_manager and sleep.
    LOAD_DURATION=$(($CHECK_INTERVAL_SECONDS - 3))
    if [ "$LOAD_DURATION" -lt 1 ]; then
        LOAD_DURATION=1 # Ensure at least 1 second
    fi

    if [ -n "$CPU_LOAD_CMD" ] || [ -n "$MEM_LOAD_CMD" ]; then
        echo "Starting $STRESS_CMD for ${LOAD_DURATION}s with args: $CPU_LOAD_CMD $MEM_LOAD_CMD"
        # Run media_manager in the background with a timeout
        $STRESS_CMD $CPU_LOAD_CMD $MEM_LOAD_CMD --timeout ${LOAD_DURATION}s &
    else
        echo "No additional load needed."
    fi

    # ---------------------------------
    # 7. Sleep for the rest of the interval
    # ---------------------------------
    echo "Sleeping for ${LOAD_DURATION} seconds..."
    sleep $LOAD_DURATION
done

