#!/usr/bin/env sh
# Minimal, dependency-free manifest sanity check (jq only).
# Full JSON Schema validation lives in panel-cli (`panel validate`); this script
# guards the invariants the host and SDKs rely on, and is runnable in CI.
set -eu

WIT="$(dirname "$0")/../wit/panel-plugin.wit"
SCHEMA="$(dirname "$0")/../manifest/plugin.schema.json"

fail() { echo "FAIL: $*" >&2; exit 1; }

[ -f "$WIT" ] || fail "missing $WIT"
[ -f "$SCHEMA" ] || fail "missing $SCHEMA"

if command -v wasm-tools >/dev/null 2>&1; then
  wasm-tools component wit "$WIT" >/dev/null || fail "WIT does not parse"
  echo "ok: WIT parses ($WIT)"
else
  echo "skip: wasm-tools not installed"
fi

jq -e '
  .["$schema"] and
  (.required | index(["id","name","version","api_version","entry","trigger","limits"])) and
  .properties.api_version.const == "1.0" and
  (.properties.trigger.oneOf | map(.properties.type.const) | sort) == ["interval","on_visible"] and
  (.properties.limits.required | sort) == ["fuel","memory_mib","timeout_ms"] and
  .properties.credentials.items.additionalProperties == false and
  (.properties.credentials.items.properties | has("value") | not)
' "$SCHEMA" >/dev/null || fail "schema invariants violated"
echo "ok: schema invariants ($SCHEMA)"

for f in "$(dirname "$0")"/../manifest/examples/*.plugin.json; do
  [ -f "$f" ] || continue
  jq -e '
    (.id | type == "string") and
    (.name | type == "string") and
    (.version | type == "string") and
    (.api_version == "1.0") and
    (.entry | test("\\.wasm$")) and
    (.trigger.type == "interval" or .trigger.type == "on_visible") and
    (.limits.memory_mib > 0 and .limits.timeout_ms > 0 and .limits.fuel > 0) and
    ((.credentials // []) | all(has("key") and has("label") and (has("value") | not)))
  ' "$f" >/dev/null || fail "manifest invalid: $f"
  echo "ok: manifest $f"
done
