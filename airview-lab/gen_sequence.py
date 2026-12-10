#!/usr/bin/env python3
import pathlib, re, struct, subprocess, sys
out=pathlib.Path(sys.argv[1])
raw=subprocess.check_output(["ffmpeg","-v","error","-f","lavfi","-i","testsrc2=size=640x480:rate=30","-frames:v","60","-c:v","libx264","-profile:v","baseline","-level","3.0","-pix_fmt","yuv420p","-preset","ultrafast","-crf","26","-x264-params","aud=1:repeat-headers=1:keyint=30:min-keyint=30:scenecut=0:bframes=0:ref=1","-f","h264","pipe:1"])
units=[n for n in re.split(rb"\x00\x00\x00\x01|\x00\x00\x01",raw) if n]
sps=next(n for n in units if n[0]&31==7)
pps=next(n for n in units if n[0]&31==8)
avcc=bytes([1,*sps[1:4],255,225])+struct.pack(">H",len(sps))+sps+bytes([1])+struct.pack(">H",len(pps))+pps
frames=[]
current=[]
for nal in units:
    typ=nal[0]&31
    if typ==9:
        if current: frames.append(b"".join(current))
        current=[]
    elif typ in (1,5):
        current.append(struct.pack(">I",len(nal))+nal)
if current: frames.append(b"".join(current))
assert len(frames)==60, len(frames)
assert frames[0][4]&31==5
assert any(f[4]&31==1 for f in frames)
def array(name,data):
    return "static const uint8_t "+name+"[] = {"+",".join(map(str,data))+"};\n"
text=array("configBytes",avcc)
for i,f in enumerate(frames): text+=array("frame"+str(i),f)
text+="static const uint8_t * const labFrames[] = {"+",".join("frame"+str(i) for i in range(len(frames)))+"};\n"
text+="static const size_t labSizes[] = {"+",".join(map(str,map(len,frames)))+"};\n"
text+="static const unsigned labFrameCount=60;\n"
out.write_text(text)
print("FIXTURE_OK: 60 frames, 640x480, 30 fps, %d bytes"%sum(map(len,frames)))
