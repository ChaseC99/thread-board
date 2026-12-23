set -eu
dir="$HOME/Library/Application Support/Agent Desk/Events"
id=$(uuidgen | tr '[:upper:]' '[:lower:]')
turn=$(uuidgen)
out="$dir/$id.json"
test ! -e "$out"
trap 'test ! -f "$out" || unlink "$out"' EXIT
sent=""
for event in UserPromptSubmit PreModelRequest PermissionRequest PreModelRequest Stop Interrupt; do
    printf '{"hook_event_name":"%s","session_id":"%s","turn_id":"%s","prompt":"excluded","tool_input":"excluded"}' "$event" "$id" "$turn" | "${1:-$HOME/Applications/Agent Desk.app/Contents/MacOS/Observe}"
    sent=$(node -e '
        const [path,event,turn,sent]=process.argv.slice(1)
        const a=require(path)
        const expected={event,turn,time:a.time}
        if(sent) expected.promptAt=Number(sent)
        require("assert").deepStrictEqual(a,expected)
        if(!a.time) process.exit(1)
        console.log(sent || a.time)
    ' "$out" "$event" "$turn" "$sent")
done
echo "6 observer transitions passed"
