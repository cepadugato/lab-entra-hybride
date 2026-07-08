#!/usr/bin/env bash
# build-unattend-iso.sh <template.j2> <out.iso> KEY=VAL ...
# Rend un gabarit autounattend et l'emballe dans une ISO (label UNATTEND).
set -euo pipefail
TPL="$1"; OUT="$2"; shift 2
work="$(mktemp -d)"
python3 - "$TPL" "$work/autounattend.xml" "$@" <<'PY'
import sys
tpl, out, *kvs = sys.argv[1:]
ctx = dict(kv.split('=', 1) for kv in kvs)
s = open(tpl, encoding='utf-8').read()
for k, v in ctx.items():
    s = s.replace('{{ ' + k + ' }}', v).replace('{{' + k + '}}', v)
open(out, 'w', encoding='utf-8').write(s)
PY
genisoimage -quiet -o "$OUT" -J -r -V UNATTEND "$work"
rm -rf "$work"
echo "wrote $OUT"
