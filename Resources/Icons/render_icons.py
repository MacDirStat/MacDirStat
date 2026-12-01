#!/usr/bin/env python3
from pathlib import Path
import subprocess
root=Path(__file__).resolve().parent
sizes={16:"16x16",32:"16x16@2x",64:"32x32@2x",128:"128x128",256:"128x128@2x",512:"256x256@2x",1024:"512x512@2x"}
for name in ("Classic","Midnight","Retro"):
 folder=root/(name+".iconset");folder.mkdir(exist_ok=True)
 for label,n in [("16x16",16),("16x16@2x",32),("32x32",32),("32x32@2x",64),("128x128",128),("128x128@2x",256),("256x256",256),("256x256@2x",512),("512x512",512),("512x512@2x",1024)]:
  subprocess.run(["rsvg-convert","-w",str(n),"-h",str(n),"-o",str(folder/("icon_"+label+".png")),str(root/(name+".svg"))],check=True)
 subprocess.run(["iconutil","-c","icns",str(folder),"-o",str(root/(name+".icns"))],check=True)
(root/"AppIcon.icns").write_bytes((root/"Classic.icns").read_bytes())
