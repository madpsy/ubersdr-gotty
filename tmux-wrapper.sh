#!/bin/bash
# Tmux session wrapper for GoTTY
# This script handles both normal SSH and session persistence via tmux

# Debug logging
echo "DEBUG: Wrapper called with args: $@" >> /tmp/wrapper-debug.log
echo "DEBUG: Number of args: $#" >> /tmp/wrapper-debug.log

# Get SSH user from environment
SSH_USER=${SSH_USER:-${USER:-$(whoami)}}

# Parse URL parameters from GoTTY
# GoTTY with --permit-arguments passes URL params as: arg=key arg=value arg=key2 arg=value2
SESSION_ID=""
FRIENDLY_NAME=""
CMD=""
NEXT_IS_SESSION=false

# Check all arguments
for arg in "$@"; do
  echo "DEBUG: Processing arg: $arg" >> /tmp/wrapper-debug.log
  
  # Check if this is the session parameter marker
  if [[ "$arg" == "arg=session" ]]; then
    NEXT_IS_SESSION=true
    echo "DEBUG: Found session parameter marker" >> /tmp/wrapper-debug.log
  # Check if previous arg was session marker, this is the value
  elif [ "$NEXT_IS_SESSION" = true ] && [[ "$arg" == arg=* ]]; then
    SESSION_ID="${arg#arg=}"
    NEXT_IS_SESSION=false
    echo "DEBUG: Found session ID: $SESSION_ID" >> /tmp/wrapper-debug.log
  # Support direct session=value format
  elif [[ "$arg" == session=* ]]; then
    SESSION_ID="${arg#session=}"
    echo "DEBUG: Found session ID (direct format): $SESSION_ID" >> /tmp/wrapper-debug.log
  # Support friendly name parameter
  elif [[ "$arg" == name=* ]]; then
    FRIENDLY_NAME="${arg#name=}"
    echo "DEBUG: Found friendly name: $FRIENDLY_NAME" >> /tmp/wrapper-debug.log
  # First non-parameter argument is the command
  elif [[ "$arg" != *=* ]] && [ -z "$CMD" ]; then
    CMD="$arg"
    echo "DEBUG: Found command: $CMD" >> /tmp/wrapper-debug.log
  fi
done

# Default command if none provided
if [ -z "$CMD" ]; then
  CMD="bash -l"
fi

# ---------------------------------------------------------------------------
# Can we log in to the host at all?
# ---------------------------------------------------------------------------
# Every terminal is an SSH login to the host. When that login fails, ssh
# (quiet, -q) says nothing and exits at once, gotty closes the window, and
# the user is left with no idea why. So a quick login is tried first, and
# when ssh itself fails (exit status 255: no connection, or no login) the
# window says what went wrong and what to look at, and stays open until
# Enter: gotty closes the window as this script ends, and anything written
# just before that can be lost with it.
#
# Only ssh's own failure stops here. Anything else (the login worked and the
# command did not, or it took too long) goes on to the terminal as before, so
# this check can never keep a working host from opening one.

HOST=host.docker.internal
HOST_PORT=22

red()  { printf '\033[1;31m%s\033[0m\r\n' "$*"; }
bold() { printf '\033[1m%s\033[0m\r\n' "$*"; }
line() { printf '%s\r\n' "$*"; }

# hold [p]: wait for Enter (10 minutes at most), then end. With p, typing p
# and Enter goes on to the login instead, where ssh asks for a password if
# the host allows one.
hold() {
  local answer=""
  line ""
  if [ "$1" = "p" ]; then
    line "Press Enter to close this window, or p and Enter to try a password instead."
  else
    line "Press Enter to close this window."
  fi
  read -r -t 600 answer || true
  if [ "$1" = "p" ] && { [ "$answer" = "p" ] || [ "$answer" = "P" ]; }; then
    line ""
    return 0
  fi
  exit 1
}

check_host_login() {
  local err rc ip from key limit=""
  # The command run is `true`; a login whose shell startup hangs must not
  # hold the window, so the whole try has a limit (connecting has its own).
  command -v timeout >/dev/null 2>&1 && limit="timeout 20"
  printf 'Connecting to the host...'
  # LogLevel INFO, not ERROR: ssh says "Connection closed by ..." (the host
  # hanging up: a ban, a penalty, too many connections) at INFO, and nothing
  # at all at ERROR.
  err=$($limit ssh -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=INFO \
          -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
          -p "$HOST_PORT" "${SSH_USER}@${HOST}" true 2>&1 </dev/null)
  rc=$?
  printf '\r\033[K'
  echo "DEBUG: login check rc=$rc: $err" >> /tmp/wrapper-debug.log
  [ "$rc" -eq 255 ] || return 0

  ip=$(awk -v h="$HOST" '$2 == h { print $1; exit }' /etc/hosts)
  # The address the host sees this container connect from: what a firewall
  # rule or a ban on the host would name.
  [ -n "$ip" ] && from=$(ip route get "$ip" 2>/dev/null |
    awk '{ for (i = 1; i < NF; i++) if ($i == "src") { print $(i + 1); exit } }')

  red "Cannot open a terminal on the host."
  line ""
  line "  ssh ${SSH_USER}@${HOST}${ip:+ ($ip)}, port ${HOST_PORT}:"
  # ssh's last word (its last two lines): not the host-key notice, nor a
  # banner the host showed before the login.
  printf '%s\n' "$err" | tr -d '\r' | sed '/^[[:space:]]*$/d; /Permanently added/d' |
    tail -n 2 | while IFS= read -r l; do line "  $l"; done
  line ""

  case "$err" in
    *"Connection refused"*)
      bold "Connection refused: is sshd running and listening on port ${HOST_PORT} of the host?"
      line "On the host, check with:  sudo ss -ltnp | grep sshd"
      line "(The terminal always uses port ${HOST_PORT}. If sshd was moved to another port, a"
      line "second Port line in /etc/ssh/sshd_config keeps it on ${HOST_PORT} as well.)"
      hold ;;
    *"banner exchange"*)
      bold "The host's sshd took the connection but never answered: is it overloaded, or"
      bold "holding back new connections (MaxStartups in /etc/ssh/sshd_config)?"
      line "On the host, check with:  sudo journalctl -u ssh --since '1 hour ago'"
      hold ;;
    *"timed out"*)
      bold "No answer from the host on port ${HOST_PORT}: is a firewall on the host dropping"
      bold "connections from this container${from:+ ($from)}?"
      line "On the host, check with:  sudo nft list ruleset   (or: sudo ufw status)"
      hold ;;
    *"Could not resolve hostname"*)
      bold "${HOST} is not known inside the terminal's container."
      line "The ubersdr-gotty service in the host's docker-compose.yml needs:"
      line "    extra_hosts:"
      line "      - \"host.docker.internal:host-gateway\""
      hold ;;
    *"No route to host"*|*"nreachable"*)
      bold "The host could not be reached on port ${HOST_PORT}: is a firewall on the host"
      bold "rejecting connections from this container${from:+ ($from)}?"
      line "On the host, check with:  sudo nft list ruleset   (or: sudo ufw status)"
      hold ;;
    *"Connection closed"*|*"Connection reset"*|*"kex_exchange_identification"*)
      bold "The host's sshd hung up before the login."
      line "After failed logins it may refuse this container${from:+ ($from)} for a while:"
      line "fail2ban, sshguard, or sshd's own PerSourcePenalties."
      line "On the host, check with:  sudo journalctl -u ssh --since '1 hour ago'"
      hold ;;
    *"Permission denied"*)
      key=$(ssh-keygen -y -f /root/.ssh/id_rsa 2>/dev/null | ssh-keygen -lf - 2>/dev/null |
        awk '{ print $2, $3 }')
      bold "The host refused the terminal's SSH key for user ${SSH_USER}."
      # shellcheck disable=SC2088  # paths as the user should read them, not expanded
      line "Its public key, ~/.ssh/ubersdr_gotty_key.pub on the host, must be in the"
      # shellcheck disable=SC2088
      line "user's ~/.ssh/authorized_keys, and the user's home and ~/.ssh must not be"
      line "writable by others. Running the UberSDR installer again puts the key back."
      [ -n "$key" ] && { line "The terminal's key:"; line "  $key"; }
      line "On the host, check with:  sudo journalctl -u ssh --since '1 hour ago'"
      hold p ;;
    *)
      bold "The SSH login to the host failed (ssh's message above)."
      line "On the host, check with:  sudo journalctl -u ssh --since '1 hour ago'"
      hold ;;
  esac
}

check_host_login

# If session ID provided, use tmux
if [ -n "$SESSION_ID" ]; then
  echo "DEBUG: Using tmux mode with session ID: $SESSION_ID" >> /tmp/wrapper-debug.log
  echo "DEBUG: Friendly name: $FRIENDLY_NAME" >> /tmp/wrapper-debug.log
  
  # Check if tmux session exists (use =SESSION_ID for exact match, not prefix match)
  if ssh -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "${SSH_USER}@host.docker.internal" "tmux has-session -t ='$SESSION_ID' 2>/dev/null"; then
    echo "DEBUG: Attaching to existing session" >> /tmp/wrapper-debug.log
    # Attach to existing session (use = for exact match)
    # Set terminal title to user@hostname using escape sequence
    exec ssh -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -t "${SSH_USER}@host.docker.internal" "printf '\033]0;%s@%s\007' \"\$USER\" \"\$(hostname)\"; TERM=screen-256color tmux attach-session -t ='$SESSION_ID'"
  else
    echo "DEBUG: Creating new session" >> /tmp/wrapper-debug.log
    # Create new detached session first, then attach to it
    # This ensures the session persists when we disconnect
    # Set TERM to screen-256color for tmux compatibility
    
    # If friendly name provided, set it as the window name
    if [ -n "$FRIENDLY_NAME" ]; then
      ssh -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "${SSH_USER}@host.docker.internal" "TERM=screen-256color tmux new-session -d -s '$SESSION_ID' -n '$FRIENDLY_NAME' $CMD"
    else
      ssh -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "${SSH_USER}@host.docker.internal" "TERM=screen-256color tmux new-session -d -s '$SESSION_ID' $CMD"
    fi
    
    # Now attach to the session and set terminal title (use = for exact match)
    exec ssh -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -t "${SSH_USER}@host.docker.internal" "printf '\033]0;%s@%s\007' \"\$USER\" \"\$(hostname)\"; TERM=screen-256color tmux attach-session -t ='$SESSION_ID'"
  fi
else
  echo "DEBUG: Using direct SSH mode (no session)" >> /tmp/wrapper-debug.log
  # No session - direct SSH without tmux (normal mode)
  # Set terminal title to user@hostname using escape sequence
  exec ssh -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -t "${SSH_USER}@host.docker.internal" "printf '\033]0;%s@%s\007' \"\$USER\" \"\$(hostname)\"; export TERM=xterm-256color; exec $CMD"
fi
