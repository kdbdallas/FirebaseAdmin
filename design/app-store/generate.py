from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import math

ROOT = Path(__file__).parent
BOLD = '/System/Library/Fonts/Supplemental/Arial Bold.ttf'
REG = '/System/Library/Fonts/Supplemental/Arial.ttf'

def background(w,h, accent):
    im=Image.new('RGB',(w,h)); p=im.load()
    for y in range(h):
        for x in range(w):
            glow=max(0,1-math.hypot((x-w*.84)/(w*.9),(y-h*.27)/(h*.56)))**2
            glow2=max(0,1-math.hypot((x-w*.03)/(w*.75),(y-h*.85)/(h*.5)))**2
            p[x,y]=tuple(min(255,int(v+glow*a+glow2*a*.32)) for v,a in zip((8,15,34),accent))
    im=im.convert('RGBA')
    layer=Image.new('RGBA',(w,h)); d=ImageDraw.Draw(layer)
    d.polygon([(w*.80,0),(w,0),(w,h*.20),(0,h*.76),(0,h*.57)],fill=(75,145,193,22))
    d.polygon([(w,h*.46),(w,h*.70),(w*.18,h),(0,h),(0,h*.94)],fill=(31,116,176,27))
    return Image.alpha_composite(im,layer)

def text_center(d, y, s, font, fill):
    d.text((660,y),s,font=font,fill=fill,anchor='mt')

def phone(source, name, kicker, lines, sub, accent):
    im=background(1320,2868,accent); d=ImageDraw.Draw(im)
    icon=Image.open(ROOT.parent.parent/'FirebaseAdmin/Assets.xcassets/AppIcon.appiconset/firebase-admin-alternative.png').convert('RGBA').resize((260,260),Image.Resampling.LANCZOS)
    icon_mask=Image.new('L',icon.size)
    ImageDraw.Draw(icon_mask).rounded_rectangle((0,0,259,259),radius=58,fill=255)
    icon.putalpha(icon_mask)
    icon=icon.resize((65,65),Image.Resampling.LANCZOS)
    im.alpha_composite(icon,(400,82)); d=ImageDraw.Draw(im)
    d.text((480,92),'Firebase Admin',font=ImageFont.truetype(BOLD,45),fill=(211,229,247))
    font=ImageFont.truetype(BOLD,108)
    for i,line in enumerate(lines): text_center(d,180+i*122,line,font,'white')
    text_center(d,463,sub,ImageFont.truetype(REG,43),(193,207,225))
    src=Image.open(ROOT/'source'/source).convert('RGB')
    width=900; height=round(src.height*width/src.width)
    src=src.resize((width,height),Image.Resampling.LANCZOS).convert('RGBA')
    x=(1320-width)//2; y=700
    shadow=Image.new('RGBA',im.size); sd=ImageDraw.Draw(shadow); sd.rounded_rectangle((x-22,y-22,x+width+22,y+height+22),radius=80,fill=(0,0,0,180)); shadow=shadow.filter(ImageFilter.GaussianBlur(48)); im.alpha_composite(shadow)
    d=ImageDraw.Draw(im); d.rounded_rectangle((x-15,y-15,x+width+15,y+height+15),radius=75,fill=(45,57,77),outline=(145,165,190),width=3)
    mask=Image.new('L',(width,height)); ImageDraw.Draw(mask).rounded_rectangle((0,0,width,height),radius=61,fill=255)
    im.paste(src,(x,y),mask)
    out=im.convert('RGB'); out.save(ROOT/'iphone-large'/name,optimize=True)
    out.resize((1206,2622),Image.Resampling.LANCZOS).save(ROOT/'iphone-medium'/name,optimize=True)

phone('performance.png','01-performance.png','PERFORMANCE', ['See how your','app is doing.'],'App starts, network requests and trends.',(14,63,117))
phone('crashes.png','02-crashes.png','CRASHLYTICS', ['Find the issues','that matter.'],'Explore crashes by version and device.',(77,35,73))
phone('messaging.png','03-messaging.png','CLOUD MESSAGING', ['Reach users','wherever you are.'],'Compose and send notifications on the go.',(15,82,93))
phone('usage.png','04-usage.png','USAGE', ['Keep an eye','on query usage.'],'See your BigQuery activity at a glance.',(78,53,27))

# Landscape iPad layout preserves the native screen aspect ratio.
w,h=2752,2064
im=background(w,h,(16,58,105)); d=ImageDraw.Draw(im)
d.text((1376,95),'YOUR FIREBASE WORKSPACE',font=ImageFont.truetype(BOLD,38),fill=(115,201,255),anchor='mt')
d.text((1376,175),'More room to see the big picture.',font=ImageFont.truetype(BOLD,100),fill='white',anchor='mt')
d.text((1376,310),'Projects and insights, together on iPad.',font=ImageFont.truetype(REG,48),fill=(193,207,225),anchor='mt')
src=Image.open(ROOT/'source/ipad.png').convert('RGBA'); src.thumbnail((2360,1500),Image.Resampling.LANCZOS)
x=(w-src.width)//2; y=470
shadow=Image.new('RGBA',im.size); ImageDraw.Draw(shadow).rounded_rectangle((x-18,y-18,x+src.width+18,y+src.height+18),radius=55,fill=(0,0,0,190)); im.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(40)))
d=ImageDraw.Draw(im); d.rounded_rectangle((x-16,y-16,x+src.width+16,y+src.height+16),radius=51,fill=(48,59,75),outline=(130,150,175),width=3)
mask=Image.new('L',src.size); ImageDraw.Draw(mask).rounded_rectangle((0,0,src.width,src.height),radius=38,fill=255); im.paste(src,(x,y),mask)
im.convert('RGB').save(ROOT/'ipad-13/01-workspace.png',optimize=True)
