#!/usr/bin/env bash
# Shim: the build is tools/build.py.
exec python3 "$(cd "$(dirname "$0")" && pwd)/build.py" "$@"
