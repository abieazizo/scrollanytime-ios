# THE PROXY, INSTALLED SO THAT IT RUNS (the audit of 2026-12-16). Sourced, not run, by every walk that pins or serves
# through mitmproxy (ship/ios/gate-walk.sh, ship/demo/walk-safearea.sh): `. ship/ios/mitm-install.sh <log file>`.
# From the walk of 12-11 on, GitHub's macOS runner answered `mitmdump: command not found` — the walks installed it
# with pip and threw pip's output away, so nothing said why, and every walk since then ran against a shell stuck on
# "Still connecting…" (no proxy, no CA): the gate's walk judged nothing for a week and the Simulator walk saw no screen.
# Now: a mitmdump already on PATH; else pip, and the scripts folder pip really wrote to put on PATH; else Homebrew's
# bottle (its own Python). What happened goes to the log named, and the walk says which mitmdump it runs — or that
# there is none, as an error.
MITM_LOG="${1:-/tmp/mitm-install.log}"
: > "$MITM_LOG"
mitm_found() { command -v mitmdump >/dev/null 2>&1; }
if ! mitm_found; then
  echo "── pip ($(python3 --version 2>&1), $(command -v python3)) ──" >> "$MITM_LOG"
  python3 -m pip install --quiet --break-system-packages mitmproxy >> "$MITM_LOG" 2>&1 || python3 -m pip install --quiet --user mitmproxy >> "$MITM_LOG" 2>&1 || true
  if ! mitm_found; then
    for d in "$(python3 -c 'import sysconfig; print(sysconfig.get_path("scripts"))' 2>/dev/null)" \
             "$(python3 -c 'import site, os; print(os.path.join(site.getuserbase(), "bin"))' 2>/dev/null)"; do
      [ -n "$d" ] && [ -x "$d/mitmdump" ] && export PATH="$d:$PATH" && echo "found in $d" >> "$MITM_LOG" && break
    done
  fi
fi
if ! mitm_found && command -v brew >/dev/null 2>&1; then
  echo "── brew ──" >> "$MITM_LOG"
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1 brew install mitmproxy >> "$MITM_LOG" 2>&1 || true
  [ -x "$(brew --prefix 2>/dev/null)/bin/mitmdump" ] && export PATH="$(brew --prefix)/bin:$PATH"
fi
if mitm_found; then
  echo "  the proxy: $(command -v mitmdump) ($(mitmdump --version 2>/dev/null | head -1))"
else
  echo "::error::mitmdump could not be installed — the walk has no proxy (the install's log follows)"
  tail -25 "$MITM_LOG"
fi
