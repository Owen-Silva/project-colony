#!/usr/bin/env bash
# Lane news-said, cloud: everything in one run. The message tests, then the pictures, then the red proofs (last: they
# break the tree). Judge by the "NEWS UNITS", "NEWS SHOTS" and "NEWS RED PROOFS" lines. Command: see cloud_news_said_shots.sh.
set -u
bad=0
FILES="${FILES:-test_news_said}" bash tools/qa/cloud_news_said.sh | tee all_units.log
grep -q "NEWS UNITS fails=0 script_errors=0" all_units.log || bad=1
bash tools/qa/cloud_news_said_shots.sh || bad=1
bash tools/qa/cloud_news_said_red.sh || bad=1
exit $bad
