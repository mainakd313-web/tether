// Makes apple-health.sh, which Tether's Turn on Apple Health button runs in a-Shell mini, from apple_health.py.
//
//   node tools/siboot/make.mjs           write apple-health.sh
//   node tools/siboot/make.mjs --check   fail when apple-health.sh isn't what apple_health.py makes
//
// The script carries the helper inside it and writes it with dash's printf, one argument per line in single
// quotes, as siboot's own install.sh writes its check.py: a heredoc fed to an a-Shell command reads the
// terminal instead. So the helper must hold no single quote, and only printable ASCII.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const source = readFileSync(join(here, "apple_health.py"), "utf8");
const target = join(here, "apple-health.sh");

const lines = source.replace(/\n$/, "").split("\n");
lines.forEach((line, i) => {
  if (!/^[\x20-\x7e]*$/.test(line)) throw new Error(`apple_health.py line ${i + 1}: printable ASCII only`);
  if (line.includes("'")) throw new Error(`apple_health.py line ${i + 1}: no single quotes (printf carries it in them)`);
});

const script = `#!/bin/sh
# Tether's Turn on Apple Health button (Band > Help and data > Apple Health) runs this in a-Shell mini through
# an ashellmini: link, as if this line were typed there:
#   pbcopy <Tether's link> | curl -fsSL https://raw.githubusercontent.com/mainakd313-web/tether/<commit>/tools/siboot/apple-health.sh | sh -s <tap>
# where <tap> is when the button was tapped (Unix seconds): a run that waited behind siboot too long is skipped.
# The link names a commit, so what runs is always this exact file. Tether's link is copied first, for siboot's
# Custom .ipa box in case anything here stops.
#
# It writes Tether's helper (apple_health.py, carried below) to ~/Documents/.tether and runs it. The helper
# starts siboot as the siboot command does and asks it, through siboot's own page, to turn on HealthKit for
# Tether's App ID and install Tether again; then it opens Tether.
#
# Written for a-Shell's dash as siboot's install.sh is: no heredoc, no exit (it can close a-Shell's window),
# no cd; dash's own printf and the a-Shell commands mkdir and python3.
# Made by tools/siboot/make.mjs from apple_health.py: edit that, then run it.
DOCS="$HOME/Documents"
DIR="$DOCS/.tether"
if [ "$TERM_PROGRAM" != "a-Shell" ]; then
  echo "This runs in a-Shell mini, from Tether's"
  echo "Apple Health page."
elif [ ! -f "$DOCS/bin/siboot" ]; then
  echo "siboot isn't installed in this app."
  echo "Install it first:"
  echo "https://github.com/FrizzleM/siboot"
elif ! mkdir -p "$DIR" 2>/dev/null; then
  echo "Tether can't write in $DOCS."
else
  printf '%s\\n' \\
${lines.map((line) => `    '${line}' \\`).join("\n")}
    > "$DIR/apple_health.py"
  python3 "$DIR/apple_health.py" "$1"
fi
`;

if (process.argv.includes("--check")) {
  let current = "";
  try {
    current = readFileSync(target, "utf8");
  } catch {}
  if (current !== script) {
    console.error("apple-health.sh is out of date: run node tools/siboot/make.mjs");
    process.exit(1);
  }
  console.log("apple-health.sh matches apple_health.py");
} else {
  writeFileSync(target, script);
  console.log(`wrote apple-health.sh (${lines.length} lines of Python)`);
}
