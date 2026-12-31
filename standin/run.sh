#!/bin/sh
# Builds the stand-in TV (once) and runs it: run.sh NAME LINKPORT PAIRPORT REMOTEPORT CONTROLPORT [plain]. Needs Java 17.
set -e
T=$(cd "$(dirname "$0")" && pwd)
OUT=${STANDIN_OUT:-$T/out}
if [ ! -f "$OUT/built" ]; then
    mkdir -p "$OUT"
    javac -nowarn -encoding UTF-8 -d "$OUT" $(find "$T/src" -name '*.java')
    touch "$OUT/built"
fi
exec java -Djava.awt.headless=true -Dfilms="$T/films" -cp "$OUT" com.ethan.home.StandIn "$@"
