#!/usr/bin/env bash
# Runs on VM 100. Starts the test servers bound to ONE address, or stops them.
# Usage: server.sh start ADDR | server.sh stop
stop_all() { pkill -u "$USER" -x iperf3; pkill -u "$USER" -x socat; sleep 0.5; }
case "${1:-}" in
  start)
    stop_all
    setsid nohup iperf3 -s -1 -B "$2" > /tmp/iperf3-srv.log 2>&1 < /dev/null &
    setsid nohup socat TCP-LISTEN:7000,bind="$2",reuseaddr,fork,nodelay PIPE > /dev/null 2>&1 < /dev/null &
    sleep 1
    ss -tln | grep -E ":(5201|7000) "
    ;;
  stop) stop_all; echo stopped ;;
  *) echo "usage: server.sh start ADDR | stop"; exit 1 ;;
esac
