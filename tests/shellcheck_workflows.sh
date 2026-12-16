#!/usr/bin/env bash
# Shellcheck every bash/sh `run:` script in the given workflow files (default:
# .github/workflows/*.yml and *.yaml). CI runs this instead of actionlint's
# built-in shellcheck pass, which is switched off there with -shellcheck=.
#
# Why not let actionlint do it: actionlint (1.7.7 to 1.7.12 at least) writes a
# script into shellcheck's stdin pipe before it starts shellcheck. A script larger
# than the 64 KiB pipe buffer blocks that write forever, so the lint job hangs
# until its timeout. review.yml's main step crossed 64 KiB. Here each script goes
# to shellcheck as a file, so size does not matter.
#
# Mirrors actionlint's shellcheck pass: only steps whose shell is bash or sh
# (default bash), ${{ }} expressions blanked to underscores of the same length,
# and actionlint's own exclusions. SHELLCHECK_OPTS from the environment still
# applies (CI excludes SC2016 that way). Exit 1 on any finding.
set -euo pipefail

command -v shellcheck >/dev/null || { echo "::error::shellcheck not found"; exit 1; }
python3 -c 'import yaml' 2>/dev/null || { echo "::error::python3 with PyYAML is required"; exit 1; }

if [ "$#" -eq 0 ]; then
  shopt -s nullglob
  set -- .github/workflows/*.yml .github/workflows/*.yaml
fi
[ "$#" -gt 0 ] || { echo "::error::no workflow files to check"; exit 1; }

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT

# Writes one NNNN.sh per script plus index.tsv: file<TAB>shell<TAB>label.
python3 - "$out" "$@" <<'PY'
import re, sys, yaml

out, files = sys.argv[1], sys.argv[2:]
expr = re.compile(r"\$\{\{.*?\}\}", re.S)
n = 0
with open(f"{out}/index.tsv", "w") as index:
    for path in files:
        with open(path) as fh:
            doc = yaml.safe_load(fh) or {}
        wf_shell = ((doc.get("defaults") or {}).get("run") or {}).get("shell")
        for job_id, job in (doc.get("jobs") or {}).items():
            job_shell = ((job.get("defaults") or {}).get("run") or {}).get("shell")
            for i, step in enumerate(job.get("steps") or [], 1):
                if "run" not in step:
                    continue
                shell = str(step.get("shell") or job_shell or wf_shell or "bash").split()[0]
                if shell not in ("bash", "sh"):
                    continue
                n += 1
                name = f"{n:04d}.sh"
                with open(f"{out}/{name}", "w") as f:
                    f.write(expr.sub(lambda m: "_" * len(m.group(0)), str(step["run"])))
                label = f"{path} jobs.{job_id} step {i} ({step.get('name', 'unnamed')})"
                index.write(f"{name}\t{shell}\t{label}\n")
PY

checked=0 failed=0
while IFS=$'\t' read -r name shell label; do
  checked=$((checked + 1))
  if ! res="$(shellcheck --norc --shell "$shell" -e SC1091,SC2194,SC2050,SC2154,SC2157 "$out/$name" 2>&1)"; then
    failed=$((failed + 1))
    echo "::error::shellcheck findings in $label"
    printf '%s\n' "${res//$out\/$name/$label}"
  fi
done < "$out/index.tsv"

echo "shellcheck: $checked script(s) checked, $failed with findings"
[ "$failed" -eq 0 ]
