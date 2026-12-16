#!/bin/bash
# Linux stand-in for tools/role-smoke.ps1 (university stage): published app + disposable fixture + Chrome.
# usage: browser.sh <projectdir> <publishdir> <db> <port>
set -e
P=$1; PUB=$2; DB=$3; PORT=$4
export ConnectionStrings__TranscriptDb="Server=localhost;Initial Catalog=$DB;User ID=sa;Password=${SQLCMDPASSWORD};TrustServerCertificate=True"
export Database__ImpersonateUser=transcript_app Database__RequireRestrictedUser=true
if [ -z "$SECRET" ]; then SECRET=$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]'); (cd $PUB && TDB_DEMO_PASSWORD=$SECRET dotnet TranscriptWeb.dll seed-demo-passwords); fi
cd $PUB; ASPNETCORE_ENVIRONMENT=Production ASPNETCORE_URLS=http://127.0.0.1:$PORT nohup dotnet TranscriptWeb.dll > /tmp/ss/harness/web-$PORT.log 2>&1 &
WEB=$!; trap "kill $WEB 2>/dev/null" EXIT
for i in $(seq 60); do grep -q "Now listening" /tmp/ss/harness/web-$PORT.log && break; sleep 0.5; done
T=/tmp/ss/harness/tests-$PORT; rm -rf $T; cp -r $P/tests $T; mkdir -p $T/node_modules; ln -s /opt/node-tools/node_modules/playwright-core $T/node_modules/playwright-core
cd $T; TDB_SMOKE_URL=http://127.0.0.1:$PORT TDB_DEMO_PASSWORD=$SECRET TDB_STAGE=${STAGE:-university} TDB_TEST_AWARD=${AWARD:-0} TDB_BROWSER=chrome node ${SCRIPT:-role-smoke.mjs}
if [ -n "$POST" ]; then eval "$POST"; fi
