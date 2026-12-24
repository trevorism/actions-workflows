#!/usr/bin/env bash
set -uo pipefail

BUILDPACK_FILE_TIMESTAMP=315532801

app_yaml="$STAGED_APP/app.yaml"
entrypoint=$(grep -E '^entrypoint:' "$app_yaml" | sed -E 's/^entrypoint:[[:space:]]*//')
cache=$(grep -oE -- '-XX:AOTCache=[^[:space:]]+' <<<"$entrypoint" | cut -d= -f2)
jar=$(grep -oE -- '-jar[[:space:]]+[^[:space:]]+' <<<"$entrypoint" | awk '{print $2}')

if [ -z "$cache" ]; then
  echo "Entrypoint does not name an AOT cache; skipping training"
  exit 0
fi

drop_cache_flag() {
  echo "::warning::$1; deploying without an AOT cache"
  sed -i -E 's/[[:space:]]*-XX:AOTCache=[^[:space:]]+//' "$app_yaml"
  rm -f "$STAGED_APP/$cache"
  exit 0
}

[ -n "$jar" ] && [ -f "$STAGED_APP/$jar" ] || drop_cache_flag "Entrypoint jar '$jar' is not staged"

touch -d "@$BUILDPACK_FILE_TIMESTAMP" "$STAGED_APP/$jar"

docker run --rm --network none --user root \
  -v "$(realpath "$STAGED_APP"):/workspace" -w /workspace \
  --entrypoint bash "$RUNTIME_IMAGE" -c '
    java -XX:AOTCacheOutput="$0" -jar "$1" > /tmp/aot-training.log 2>&1 &
    pid=$!
    for attempt in $(seq 1 90); do
      curl -sf -o /dev/null http://localhost:8080/ping && break
      kill -0 $pid 2>/dev/null || break
      sleep 1
    done
    for path in /ping /; do curl -s -o /dev/null http://localhost:8080$path; done
    kill -TERM $pid 2>/dev/null
    wait $pid
    grep -E "Startup completed|AOTCache creation" /tmp/aot-training.log
    chmod a+r "$0" 2>/dev/null
  ' "$cache" "$jar" || drop_cache_flag "The training run failed"

[ -s "$STAGED_APP/$cache" ] || drop_cache_flag "The training run wrote no cache"
echo "AOT cache $cache: $(du -h "$STAGED_APP/$cache" | cut -f1), trained against $(stat -c '%Y %s %n' "$STAGED_APP/$jar")"
