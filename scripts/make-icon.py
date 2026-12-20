from PIL import Image, ImageDraw, ImageFilter
base = [
"................",
"................",
".......hf.......",
".......ff.......",
"......ffff......",
"...fhffffffff...",
"..fhffffffffff..",
"..fffoffffofff..",
"..fffoffffofff..",
".fffbffffffbfff.",
".ffffffffffffff.",
"..ffffffffffff..",
"..############..",
"...ff......ff...",
"................",
"................",
]
col = {'f':(168,155,255),'h':(212,204,255),'#':(122,107,224),'o':(26,20,48),'b':(255,158,184)}
S=1024
img=Image.new("RGBA",(S,S),(0,0,0,0))
# squircle background, macOS grid: 824x824 centered
m=100; r=185
bg=Image.new("RGBA",(S,S),(0,0,0,0))
d=ImageDraw.Draw(bg)
for y in range(m,S-m):
    t=(y-m)/(S-2*m)
    c=(int(34-16*t),int(30-14*t),int(58-26*t),255)
    d.line([(m,y),(S-m,y)],fill=c)
mask=Image.new("L",(S,S),0); ImageDraw.Draw(mask).rounded_rectangle([m,m,S-m,S-m],radius=r,fill=255)
img.paste(bg,(0,0),mask)
# glow
glow=Image.new("RGBA",(S,S),(0,0,0,0))
ImageDraw.Draw(glow).ellipse([300,330,724,754],fill=(168,155,255,90))
glow=glow.filter(ImageFilter.GaussianBlur(90))
gl=Image.new("RGBA",(S,S),(0,0,0,0)); gl.paste(glow,(0,0),mask)
img=Image.alpha_composite(img,gl)
# mascot bbox cols1..14 rows2..13 -> 14x12 ; pixel size 40 -> 560x480
p=40; x0=(S-14*p)//2 - 1*p; y0=(S-12*p)//2 - 2*p + 20
d=ImageDraw.Draw(img)
for y,row in enumerate(base):
    for x,ch in enumerate(row):
        if ch in col:
            d.rectangle([x0+x*p,y0+y*p,x0+(x+1)*p-1,y0+(y+1)*p-1],fill=col[ch]+(255,))
img.save("/tmp/icon/AppIcon.png")
img.save("/tmp/icon/AppIcon.icns")
img.resize((256,256),Image.LANCZOS).save("/tmp/icon/preview.png")
