set -eu
dir="$HOME/Library/Application Support/Agent Desk/Events"
id=$(uuidgen | tr '[:upper:]' '[:lower:]')
turn=$(uuidgen)
out="$dir/$id.json"
test ! -e "$out"
for event in UserPromptSubmit PreModelRequest PermissionRequest PreModelRequest Stop Interrupt; do
printf '{"hook_event_name":"%s","session_id":"%s","turn_id":"%s","prompt":"excluded","tool_input":"excluded"}' "$event" "$id" "$turn" | "$HOME/Applications/Agent Desk.app/Contents/MacOS/Observe"
node -e 'let a=require(process.argv[1]);if(a.event!==process.argv[2]||a.turn!==process.argv[3]||Object.keys(a).length!==3||!a.time)process.exit(1)' "$out" "$event" "$turn"
done
echo "6 observer transitions passed"
unlink "$out"
