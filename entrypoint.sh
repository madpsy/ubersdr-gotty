#!/bin/bash
set -e

# Ensure .ssh directory exists
mkdir -p /root/.ssh

# Handle directory mount at /ssh-keys
if [ -d /ssh-keys ]; then
  cp -r /ssh-keys/* /root/.ssh/ 2>/dev/null || true
fi

# Fix permissions for all SSH keys
if [ -d /root/.ssh ]; then
  chmod 700 /root/.ssh
  chmod 600 /root/.ssh/* 2>/dev/null || true
  chmod 644 /root/.ssh/*.pub 2>/dev/null || true
fi

# Validate SSH private key exists, is readable, and is cryptographically valid
PRIVATE_KEY="/root/.ssh/id_rsa"
PUBLIC_KEY="/root/.ssh/id_rsa.pub"

if [ ! -f "$PRIVATE_KEY" ]; then
  echo "ERROR: SSH private key not found at $PRIVATE_KEY" >&2
  echo "       Mount your key with: -v /path/to/key:/root/.ssh/id_rsa:ro" >&2
  echo "       Or mount a directory with: -v /path/to/.ssh:/ssh-keys:ro" >&2
  exit 1
fi

if [ ! -r "$PRIVATE_KEY" ]; then
  echo "ERROR: SSH private key at $PRIVATE_KEY is not readable (check file permissions)" >&2
  exit 1
fi

# Validate the key is a valid, unencrypted SSH private key by deriving the public key from it.
# This catches: empty files, truncated keys, wrong format, passphrase-protected keys.
if ! ssh-keygen -y -f "$PRIVATE_KEY" > /dev/null 2>&1; then
  echo "ERROR: SSH private key at $PRIVATE_KEY is invalid, corrupt, or passphrase-protected" >&2
  echo "       The key must be a valid, passwordless SSH private key" >&2
  exit 1
fi

if [ ! -f "$PUBLIC_KEY" ]; then
  echo "WARNING: SSH public key not found at $PUBLIC_KEY" >&2
  echo "         Continuing — ssh does not require the .pub file to connect" >&2
fi

# Use SSH_USER env var, fallback to USER env var, or default to current user
export SSH_USER=${SSH_USER:-${USER:-$(whoami)}}

# Safety net: refuse to SSH as root — it almost certainly means USER was not
# passed correctly from the host (e.g. compose run via sudo without GOTTY_USER set).
if [ "$SSH_USER" = "root" ]; then
  echo "ERROR: SSH_USER resolved to 'root' — this is almost certainly wrong." >&2
  echo "       Ensure the USER or SSH_USER environment variable is set to the actual host username." >&2
  echo "       The install script sets GOTTY_USER=\$ACTUAL_USER to prevent this." >&2
  exit 1
fi

# Export REMOTE_HOST for use by wrapper script
export REMOTE_HOST=${REMOTE_HOST:-host.docker.internal}

echo "SSH key validated. Connecting as ${SSH_USER}@${REMOTE_HOST}"

# If no custom command provided, use wrapper (handles both normal and session modes)
if [ "$#" -eq 0 ] || [ "$1" = "--permit-write" ]; then
  # Wrapper decides: no session param = direct SSH, session param = tmux
  exec gotty --permit-write --permit-arguments /usr/local/bin/tmux-wrapper.sh
else
  exec gotty "$@"
fi
