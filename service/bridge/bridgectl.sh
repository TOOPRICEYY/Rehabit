#!/bin/zsh
# Rehabit Bridge login agents: zsh ~/Rehabit-Bridge/bridgectl.sh status|start|stop|restart|logs
set -u
HERE=${0:A:h}
AGENTS=(local.rehabit-bridge.server local.rehabit-bridge.rebuild local.rehabit-bridge.tunnel)
D=gui/$(id -u)
case ${1:-status} in
  start)
    # bootstrap fails while an agent of the same name is still shutting down,
    # so each one is tried a few times, and a failure is reported.
    for a in $AGENTS; do
      [[ -f ~/Library/LaunchAgents/$a.plist ]] || continue
      launchctl print $D/$a >/dev/null 2>&1 && continue
      for try in 1 2 3 4 5; do
        launchctl bootstrap $D ~/Library/LaunchAgents/$a.plist 2>/dev/null && break
        sleep 2
      done
      launchctl print $D/$a >/dev/null 2>&1 || echo "$a: could not be started" >&2
    done ;;
  stop)
    # bootout returns before the program has exited (cloudflared drains its
    # connections first): wait until each agent is gone, up to 45 seconds.
    for a in $AGENTS; do launchctl bootout $D/$a 2>/dev/null; done
    for a in $AGENTS; do
      for i in {1..45}; do launchctl print $D/$a >/dev/null 2>&1 || break; sleep 1; done
    done ;;
  restart) zsh "$0" stop; zsh "$0" start ;;
  logs)    tail -n 20 "$HERE/access.log" "$HERE/data/rebuild.log" 2>/dev/null ;;
  status)
    for a in $AGENTS; do
      if launchctl print $D/$a >/dev/null 2>&1; then
        state=$(launchctl print $D/$a | awk -F'= ' '/^\tstate/{print $2; exit}')
        echo "$a: loaded (${state:-?})"
      else
        echo "$a: not loaded"
      fi
    done ;;
  *) echo "usage: bridgectl.sh status|start|stop|restart|logs"; exit 2 ;;
esac
