#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
{ echo 'import AppKit';echo 'enum Probe {';sed -n '/static func bounds(/,/^    }/p' main.swift;echo '}'
cat <<'SWIFT'
var checks=0
for frame in [NSRect(x:0,y:0,width:1280,height:685),NSRect(x:-1728,y:800,width:1728,height:1024),NSRect(x:1792,y:-470,width:1040,height:405)] {
    for x in [frame.minX,frame.midX,frame.maxX-25] {
        for height:CGFloat in [76,129,484,1390] {
            let b=NSRect(x:x,y:frame.maxY,width:25,height:24)
            let rect=Probe.bounds(frame,b,height)
            precondition(frame.contains(rect) && rect.maxY<=b.minY-4 && rect.height<=484)
            checks+=1
        }
    }
}
print(checks,"panel placement checks passed")
SWIFT
} | swift -
