#!/bin/bash
# Tor Browser keeps its profile, cache and Tor state under
# /opt/tor-browser/Browser/TorBrowser/Data (not $HOME). When compose mounts a
# tmpfs there, the mount comes up root-owned; hand it to the desktop user so
# Tor Browser can write, and so nothing of the session ever touches the disk.
set -e

DATA_DIR="/opt/tor-browser/Browser/TorBrowser/Data"

if grep -q " ${DATA_DIR} " /proc/mounts; then
    mkdir -p "$DATA_DIR"
    if id abc >/dev/null 2>&1; then
        chown -R abc:abc "$DATA_DIR" 2>/dev/null || true
    fi
fi
