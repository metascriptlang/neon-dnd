#!/bin/sh
# neon-dnd gate: one entry imports every module that holds tests, so each test is built and run once per target
# (a run per file rebuilt and reran every test its imports hold). .jms modules are JS-only.
MSC=${MSC:-msc}
cd "$(dirname "$0")/.."
entry() { grep -rl '^test "' src | grep -E "$1" | sort | sed 's|^|import "../|; s|$|";|'; }
entry '\.ms$' > tests/allNative.ms
entry '\.j?ms$' > tests/allJs.ms
fail=0
"$MSC" test tests/allNative.ms || fail=1
"$MSC" test --target=js tests/allJs.ms || fail=1
exit $fail
