#!/usr/bin/env bash
set +e
echo "@@cloudtest-begin@@"
xvfb-run -a -s "-screen 0 1920x1080x24" bash .cloudtest-job/command.sh
code=$?
echo "@@cloudtest-exit=${code}@@"
exit $code
