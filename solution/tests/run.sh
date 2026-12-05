#!/usr/bin/env bash
# Run every test: bash solution/tests/run.sh
cd "$(dirname "$0")" || exit 1
status=0
for t in test_*.sh; do
  bash "$t" || status=1
done
[ "$status" -eq 0 ] && echo "All tests passed." || echo "Some tests failed."
exit "$status"
