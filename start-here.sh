#!/usr/bin/env sh
set -eu
cd "$(dirname "$0")"
echo "LLM+ AutoProfiler - Maximons"
echo
echo "The verified probe path is currently Windows."
echo "Linux and macOS probe support is prepared as the next stage and is not promised as verified yet."
echo
if [ -f "site/index.html" ]; then
  echo "Open site/index.html in your browser to build a node graph from a profile."
fi
