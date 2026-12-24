#!/usr/bin/env bash
set -uo pipefail

BUILDPACK_FILE_TIMESTAMP=315532801

app_yaml="$STAGED_APP/app.yaml"
entrypoint=$(grep -E '^entrypoint:' "$app_yaml" | sed -E 's/^entrypoint:[[:space:]]*//')
cache=$(grep -oE -- '-XX:AOTCache=[^[:space:]]+' <<<"$entrypoint" | cut -d= -f2)
jar=$(grep -oE -- '-jar[[:space:]]+[^[:space:]]+' <<<"$entrypoint" | awk '{print $2}')
plain_entrypoint=$(sed -E 's/[[:space:]]*-XX:AOTCache=[^[:space:]]+//' <<<"$entrypoint")

if [ -z "$cache" ]; then
  echo "Entrypoint does not name an AOT cache; skipping training"
  exit 0
fi

drop_cache_flag() {
  echo "::warning::$1; deploying without an AOT cache"
  sed -i -E 's/[[:space:]]*-XX:AOTCache=[^[:space:]]+//' "$app_yaml"
  rm -f "$STAGED_APP/$cache" "$STAGED_APP/$cache.release"
  exit 0
}

[[ "$entrypoint" =~ ^java[[:space:]] && "$entrypoint" != *"'"* ]] || drop_cache_flag "Entrypoint is not a plain java command"
[ -n "$jar" ] && [ -f "$STAGED_APP/$jar" ] || drop_cache_flag "Entrypoint jar '$jar' is not staged"

touch -d "@$BUILDPACK_FILE_TIMESTAMP" "$STAGED_APP/$jar"

training_command=$(sed -E "s/^java /java -XX:AOTCacheOutput=$cache /" <<<"$plain_entrypoint")

training_output=$(docker run --rm --network none --user root \
  -v "$(realpath "$STAGED_APP"):/workspace" -w /workspace \
  --entrypoint bash "$RUNTIME_IMAGE" -c '
    $2 > /tmp/aot-training.log 2>&1 &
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
    java_home=$(java -XshowSettings:properties -version 2>&1 | sed -n "s/^ *java.home = //p")
    cp "$java_home/release" "$0.release" && echo "java.home=$java_home"
    chmod a+r "$0" "$0.release" 2>/dev/null
  ' "$cache" "$jar" "$training_command") || drop_cache_flag "The training run failed"
echo "$training_output"

java_home=$(sed -n 's/^java.home=//p' <<<"$training_output")
[ -s "$STAGED_APP/$cache" ] || drop_cache_flag "The training run wrote no cache"
[ -n "$java_home" ] && [ -s "$STAGED_APP/$cache.release" ] || drop_cache_flag "The training image's JDK release file was not captured"

guarded_entrypoint="sh -c 'cmp -s $java_home/release $cache.release && [ \"\$(stat -c %Y $jar)\" = $BUILDPACK_FILE_TIMESTAMP ] && exec $entrypoint; exec $plain_entrypoint'"
GUARDED_ENTRYPOINT="$guarded_entrypoint" awk '/^entrypoint:/ { print "entrypoint: " ENVIRON["GUARDED_ENTRYPOINT"]; next } { print }' "$app_yaml" > "$app_yaml.guarded"
mv "$app_yaml.guarded" "$app_yaml"

echo "AOT cache $cache: $(du -h "$STAGED_APP/$cache" | cut -f1), trained against $(stat -c '%Y %s %n' "$STAGED_APP/$jar")"
echo "Entrypoint: $guarded_entrypoint"
