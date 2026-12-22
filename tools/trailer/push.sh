#!/usr/bin/env bash
# Lane trailer: commit tools/trailer/ and push the lane branch (e-mails masked). bash tools/trailer/push.sh "message"
set -e
git add tools/trailer
git commit -qm "trailer: $1

Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>" || true
git push origin lane/trailer-game 2>&1 | sed -E 's/[[:alnum:]._%+-]+@[[:alnum:].-]+\.[a-z]+/<email>/g' | tail -1
