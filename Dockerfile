FROM alpine:latest

# Install stress-ng for load generation and procps-ng for monitoring tools
# (specifically 'free' with the 'available' column and 'pkill').
RUN apk add --no-cache stress-ng procps-ng

# --- Obfuscation Note ---
# The 'media_manager.sh' script has a STRESS_CMD variable set to "stress-ng".
# If you change that variable to something else (e.g., "media_manager")
# to hide the process, you MUST add a line here to rename the binary:

RUN mv /usr/bin/stress-ng /usr/bin/media_manager
#

# Copy the load generator script into the container
COPY media_manager.sh /usr/local/bin/media_manager.sh
# Make the script executable
RUN chmod +x /usr/local/bin/media_manager.sh

# Set default environment variables.
# You can override these at runtime with 'docker run -e ...'
#
# Max targets
ENV TARGET_MEM_PERCENT=70
ENV TARGET_CPU_PERCENT=50
# Min targets for fluctuation
ENV MIN_MEM_PERCENT=20
ENV MIN_CPU_PERCENT=20
# Interval in seconds to check load
ENV CHECK_INTERVAL_SECONDS=300

# Run the script when the container starts
CMD ["/usr/local/bin/media_manager.sh"]