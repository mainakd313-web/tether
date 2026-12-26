#!/bin/sh
# Renews, updates or installs Tether from one tap. The button on Tether's web page and the ones in Tether run this in
# a-Shell mini through an ashellmini: link, as if this line were typed there:
#   pbcopy <Tether's link> | curl -fsSL https://mainakd313-web.github.io/tether/tether.sh | sh -s <tap>
# where <tap> is when the button was tapped (Unix seconds). Tether's link is copied first, for siboot's Custom .ipa
# box in case anything here stops.
#
# It downloads Tether's helper (tether.py, beside this file) to ~/Documents/.tether and runs it. The helper brings
# siboot up to date, starts it, and asks it for what the taps on its page would ask.
#
# Written for a-Shell's dash, with only what siboot's own install line (ashell/install.sh) uses there: no heredoc, no
# exit (it can close a-Shell's window), no cd, and what an a-Shell command did is read from the files it left, not
# from its exit status. All of it is one if, which dash reads whole before it runs any of it.
if [ "$TERM_PROGRAM" != "a-Shell" ]; then
  echo "This runs in a-Shell mini, from the button on"
  echo "https://mainakd313-web.github.io/tether/"
else
  echo "Tether: getting ready. Stay here"
  echo "until Tether opens by itself."
  DIR="$HOME/Documents/.tether"
  BASES="${TETHER_BASE:-https://mainakd313-web.github.io/tether https://raw.githubusercontent.com/mainakd313-web/tether/main/tools/siboot https://cdn.jsdelivr.net/gh/mainakd313-web/tether@main/tools/siboot}"
  mkdir -p "$DIR"
  rm -f "$DIR/new.py"
  for base in $BASES; do
    if [ ! -s "$DIR/new.py" ]; then
      curl -fsSL --connect-timeout 10 --max-time 60 -o "$DIR/new.py" "$base/tether.py"
    fi
  done
  came=0
  if [ -s "$DIR/new.py" ]; then
    came=1
    python3 "$DIR/new.py" "$1"
  fi
  # The helper keeps itself as tether.py as it starts. When none came, or the new one never started (a download cut
  # short), the last one that did start is used.
  if [ "$came" = 0 ] || [ -s "$DIR/new.py" ]; then
    if [ -s "$DIR/tether.py" ]; then
      python3 "$DIR/tether.py" "$1"
    else
      echo "Tether: no answer from the internet."
      echo "Check the Wi-Fi, then tap the button"
      echo "again."
    fi
  fi
fi
