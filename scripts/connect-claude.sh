#!/bin/bash
# Connects the app to the Claude Code on this Mac. Most people don't need this: the app has a button
# for the Claude app, and copy and paste for everyone else. This is for someone who uses Claude Code
# already. Run it once, yourself, from the project folder:
#
#     ./scripts/connect-claude.sh            connect
#     ./scripts/connect-claude.sh --remove   disconnect
#
# Why: the app is sandboxed and has no internet access, so it can't start other programs.
# macOS lets it run only scripts that YOU put in the folder below. The app can't write there.
# This makes one short script in that folder. It passes the words of your recording to Claude Code
# and hands the answer back. All of Claude's tools are switched off, so it can't read files, run
# commands or open web pages.
set -euo pipefail

# (CAPTURE_ONLY_SCRIPTS is only for testing the script without connecting the app.)
FOLDER="${CAPTURE_ONLY_SCRIPTS:-$HOME/Library/Application Scripts/com.benvermeulen.CaptureOnly}"
SCRIPT="$FOLDER/ask-claude.sh"
NAME="Clipo"

if [[ "${1:-}" == "--remove" ]]; then
    rm -f "$SCRIPT"
    echo "Done. $NAME can no longer reach Claude."
    exit 0
fi

CLAUDE="$(command -v claude || true)"
if [[ "$CLAUDE" != /* ]]; then
    CLAUDE=""
    for place in "$HOME/.local/bin/claude" "$HOME/.claude/local/claude" "$HOME/npm-global/bin/claude" \
                 "$HOME/.npm-global/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude; do
        if [[ -x "$place" ]]; then CLAUDE="$place"; break; fi
    done
fi
if [[ -z "$CLAUDE" ]]; then
    echo "I couldn't find Claude Code on this Mac." >&2
    echo "Install it from https://code.claude.com, type  claude  once to sign in, then run this again." >&2
    exit 1
fi
NODE="$(command -v node || true)"
TOOLS="$(dirname "$CLAUDE")"
if [[ "$NODE" == /* ]]; then TOOLS="$TOOLS:$(dirname "$NODE")"; fi

mkdir -p "$FOLDER"
chmod 700 "$FOLDER"
rm -f "$SCRIPT"
{
    echo '#!/bin/bash'
    echo "# Made by connect-claude.sh for $NAME. Text in, text out. Delete this file to disconnect."
    printf 'CLAUDE=%q\n' "$CLAUDE"
    # macOS starts this script with almost nothing set, and Claude Code needs these to find your sign-in.
    printf 'export HOME=%q USER=%q PATH=%q\n' "$HOME" "$(id -un)" "$TOOLS:/usr/bin:/bin:/usr/sbin:/sbin"
    cat <<'INNER'
set -u
umask 077
WORK="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK"' EXIT
cd "$WORK" || exit 1
head -c 4000000 > prompt.txt
# No tools, none of your own Claude settings, hooks or connectors, and nothing kept afterwards.
"$CLAUDE" -p --safe-mode --tools "" --disallowedTools "mcp__*" --strict-mcp-config --no-session-persistence \
    --output-format json --json-schema "$1" --model sonnet < prompt.txt &
ASK=$!
# Give up after five minutes.
( sleep 300 & NAP=$!; trap 'kill "$NAP"; exit' TERM; wait "$NAP"; touch late; kill "$ASK" ) > /dev/null 2>&1 &
LIMIT=$!
wait "$ASK"
CODE=$?
kill "$LIMIT" 2> /dev/null
if [[ -e late ]]; then echo "It took longer than five minutes." >&2; fi
exit "$CODE"
INNER
} > "$SCRIPT"
chmod 700 "$SCRIPT"

echo "Connected to: $CLAUDE"
echo "The script is here if you want to read it: $SCRIPT"
echo "Checking that Claude answers. This uses a little of your Claude plan and can take a minute..."
TROUBLE="$(mktemp)"
trap 'rm -f "$TROUBLE"' EXIT
# With nothing else set, the way the app starts it.
ANSWER="$(printf 'Put the word ready in the field.' | env -i "$SCRIPT" '{"type":"object","properties":{"said":{"type":"string"}},"required":["said"]}' 2> "$TROUBLE" || true)"
if [[ "$ANSWER" == *'"structured_output"'* ]]; then
    echo ""
    echo "Done. Claude is ready. Go back to $NAME."
else
    rm -f "$SCRIPT"
    REASON="$(printf '%s' "$ANSWER" | sed -n 's/.*"result":"\([^"]*\)".*/\1/p' | head -1)"
    if [[ -z "$REASON" ]]; then REASON="$(tail -n 1 "$TROUBLE")"; fi
    echo "" >&2
    if [[ -n "$REASON" ]]; then echo "Claude Code said: $REASON" >&2; fi
    echo "It isn't connected yet. Type  claude  and check that you are signed in, then run this again." >&2
    exit 1
fi
