"""Writes autocorrect test cases: category, previous word, typed, expected, touch offsets.

Usage: python3 -I make_cases.py <words.txt> <out.tsv> [seed]
Touch cases are random but repeatable: tune on one seed, check on another.
"""
import random
import re
import sys

words_path, out_path = sys.argv[1], sys.argv[2]
rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 1)

# Common misspellings (typed>meant). Everyday ones, spelled the Australian way.
MISSPELT = """teh>the hte>the taht>that wiht>with adn>and nad>and yuo>you yoru>your waht>what hwo>how hwat>what
jsut>just liek>like knwo>know thier>their becuase>because becasue>because beacuse>because recieve>receive
recieved>received beleive>believe acheive>achieve freind>friend freinds>friends wierd>weird definately>definitely
definitly>definitely defiantely>definitely seperate>separate seperately>separately tommorow>tomorrow tomorow>tomorrow
tommorrow>tomorrow occured>occurred occuring>occurring untill>until wich>which whcih>which alot>a_lot accomodate>accommodate
accomodation>accommodation embarass>embarrass embarassing>embarrassing goverment>government enviroment>environment
neccessary>necessary necesary>necessary calender>calendar restaraunt>restaurant resturant>restaurant restarant>restaurant
buisness>business bussiness>business beautifull>beautiful beutiful>beautiful tounge>tongue vaccum>vacuum truely>truly
arguement>argument begining>beginning comming>coming completly>completely dissapear>disappear dissapoint>disappoint
dissapointed>disappointed existance>existence familar>familiar finaly>finally foriegn>foreign gaurd>guard
happend>happened immediatly>immediately independant>independent intresting>interesting knowlege>knowledge
libary>library lisense>license maintainance>maintenance mispell>misspell noticable>noticeable occassion>occasion
occasionaly>occasionally posession>possession prefered>preferred probaly>probably probly>probably publically>publicly
realy>really reccomend>recommend recomend>recommend refered>referred relevent>relevant religous>religious
rember>remember remeber>remember remmeber>remember repitition>repetition rythm>rhythm shedule>schedule
similiar>similar sincerly>sincerely speach>speech succesful>successful successfull>successful suprise>surprise
suprised>surprised temperture>temperature thats>that's dont>don't cant>can't wont>won't didnt>didn't doesnt>doesn't
isnt>isn't wasnt>wasn't couldnt>couldn't wouldnt>wouldn't shouldnt>shouldn't im>I'm ive>I've youre>you're
theyre>they're theres>there's whats>what's wednsday>Wednesday wensday>Wednesday febuary>February tuseday>Tuesday
thrusday>Thursday satruday>Saturday probelm>problem porblem>problem peopel>people poeple>people abotu>about
aobut>about agian>again alwasy>always allways>always anwser>answer answe>answer befor>before beofre>before
brithday>birthday birhtday>birthday chnage>change cna>can coudl>could woudl>would shoudl>should dinenr>dinner
doign>doing goign>going gonig>going evreyone>everyone everone>everyone frist>first fro>for_ftw gald>glad
gerat>great graet>great hapy>happy haev>have hvae>have heer>here herat>heart hosue>house imporant>important
importnat>important lsat>last latre>later litle>little lokk>look loev>love makign>making mesage>message
messgae>message mornign>morning mroe>more nubmer>number ohter>other oen>one outisde>outside pelase>please
plase>please pleae>please quesiton>question quiet>quiet rihgt>right smae>same soemthing>something somethign>something
somthing>something somone>someone soudn>sound sotp>stop tahnks>thanks thnaks>thanks thansk>thanks tiem>time
tihs>this thsi>this tonihgt>tonight tongiht>tonight togehter>together tolk>talk tyring>trying understnad>understand
vrey>very waitng>waiting wnat>want watn>want weekedn>weekend wokr>work wrok>work writting>writing yesturday>yesterday
yesterady>yesterday yera>year exersise>exercise exellent>excellent excelent>excellent experiance>experience
garantee>guarantee greatful>grateful hieght>height humourous>humorous hygeine>hygiene interupt>interrupt
jelous>jealous liason>liaison manuever>manoeuvre millenium>millennium mischevious>mischievous neice>niece
nieghbour>neighbour niether>neither paralell>parallel perseverence>perseverance persue>pursue pharoah>pharaoh
playright>playwright priviledge>privilege pronounciation>pronunciation questionaire>questionnaire rasberry>raspberry
sacrafice>sacrifice seige>siege sentance>sentence sieze>seize strenght>strength supercede>supersede tendancy>tendency
threshhold>threshold tyrany>tyranny unforseen>unforeseen useable>usable wether>whether wellcome>welcome wherever>wherever
color>colour favorite>favourite realize>realise organize>organise neighbor>neighbour center>centre traveling>travelling
apologize>apologise behavior>behaviour honor>honour humor>humour recognize>recognise gray>grey"""

# Missed spaces, or the letter under the space bar hit instead of it.
JOINED = """thankyou>thank you inthe>in the ofthe>of the tothe>to the onthe>on the atthe>at the forthe>for the andthe>and the
iwill>I will ihave>I have youare>you are itis>it is thisis>this is thatis>that is goodmorning>good morning
seeyou>see you iam>I am doyou>do you areyou>are you canyou>can you haveyou>have you willyou>will you letme>let me
howare>how are whatare>what are ithink>I think iknow>I know tobe>to be willbe>will be wantto>want to needto>need to
haveto>have to goingto>going to alittle>a little rightnow>right now atleast>at least eachother>each other
noone>no one aswell>as well infact>in fact ofcourse>of course happybirthday>happy birthday
thanknyou>thank you goodbmorning>good morning seenyou>see you howvare>how are rightbnow>right now wantvto>want to
needbto>need to goingnto>going to havebto>have to lastbnight>last night nextnweek>next week verybgood>very good"""

# Names of days, places and so on that Apple capitalises for you.
CAPS = """monday tuesday wednesday thursday friday saturday sunday january february april june july september october
november december australia sydney melbourne brisbane perth adelaide canberra london paris america england france
germany japan china india italy spain english french german japanese chinese italian spanish australian american
british christmas easter europe africa asia david michael sarah emma james thomas google facebook""".split()

# Must be left exactly as typed.
KEEP = """lol lmao omg btw idk tbh imo ngl brb gonna wanna gotta kinda sorta dunno yeah yep nah nope haha hahaha hehe
hmm ugh ooh aww yay meh arvo servo brekkie barbie bottlo maccas tradie ute mozzie smoko sunnies thongs esky
footy bogan ta cheers mate reckon heaps doona trackies sanga snag bikkie chook dunny fair app apps wifi emoji emojis
selfie podcast vlog blog meme memes hashtag screenshot username login signup backend frontend python
github linux ios bitcoin crypto
vegan latte chai matcha sushi ramen pho kimchi tofu quinoa hummus halloumi yoga pilates gym deadlift deadlifts
squats reps cardio protein creatine macros sriracha gnocchi risotto prosecco aperol covid vax rona
Kev Jaxon Saoirse Niamh Xanthe Zoe Nguyen Siobhan Aarav Priya Mateo Luca Arlo Isla Maeve Kai Jai Tahlia Bodhi
Koa Zali Mila Indi Ngaio Anh Linh Rohan Arjun Dylan Kylie Shazza Gazza Dazza Bazza Macca
Woolworths Bunnings Kmart Coles Aldi Vegemite Geelong Wollongong Parramatta Woolloomooloo Katoomba Bondi Cronulla
Noosa Byron Toowoomba Ballarat Bendigo Dubbo Wagga Uluru Kakadu
brb ily wyd hbu rn fyi asap diy rsvp eta faq pdf usb gps dvd nfl afl nrl""".split()

# Correct everyday text: nothing here should be changed.
SENTENCES = """hey are you free tonight|i was thinking we could grab dinner near the station|can you send me the address
no worries mate see you soon|i'm running about ten minutes late sorry|did you end up watching the game last night
the kids are asleep so keep it quiet|what time does the shop close on sunday|i left my keys on the kitchen bench
could you pick up some milk and bread on the way home|that was the best coffee i've had in ages
we should book the flights before they get too expensive|my phone is about to die so i'll call you later
she said she would be there by half past six|it's way too hot to go for a run today
let me know when you get home safe|i don't think it's going to rain this arvo|he's got a meeting at nine so ring him after that
they were meant to deliver the couch this morning|i can't believe how much rent has gone up
do you reckon we'll need jackets|just finished work and heading to the gym|the code works but the tests are failing
i'll push the fix and you can review it|we need to sort out the invoice before friday|your parcel is at the front door
form a line here please|he went from bad to worse|i need a new pair of shoes for the wedding
the dog ate my lunch off the table|there are too many people in here|her brother is moving to perth next month
it was a bit of a weird day to be honest|how long will it take to get there|i'm keen if you are
the train was packed so i had to stand|we went to the beach and it was freezing|not sure if i can make it but i'll try
thanks for having us over we had a great time|who else is coming to the party|i got the job and i start in two weeks
my back is sore from lifting boxes all day|is it ok if i bring a friend|that movie was pretty average
where did you park the car|he owes me fifty bucks|i'd rather stay in and order a pizza
the wifi is down again|can we reschedule to thursday instead|i haven't heard back from them yet
you were right about the traffic|make sure you lock the back door|it costs a lot more than i thought
i love the way the light hits the water|the cat has been sick twice today|we ran out of petrol on the highway
send it through when you get a chance|i've never been to japan but i'd love to go|the doctor said it's nothing to worry about
she's good at maths but hates it|keep the receipt in case it doesn't fit|he did well on the test
we'll see how it goes|i was ill all week|the shed is full of junk|they said its tail was white
were you at home when it happened|she wed him in the spring|lets in a lot of light|i hit the ball over the fence
a cup of tea would be lovely|on the other hand it might be fine|to be fair he did warn us|we are so done with this""".replace("\n", "|").split("|")

# Held out: never tuned on. Only look at the totals.
HELD_MISSPELT = """abscence>absence acommodate>accommodate aparent>apparent apparantly>apparently appearence>appearance
athiest>atheist basicly>basically becomming>becoming beggining>beginning belive>believe carrer>career catagory>category
cemetary>cemetery cheif>chief collegue>colleague concious>conscious curiousity>curiosity decieve>deceive
definate>definite dilema>dilemma diffrent>different eigth>eighth equiptment>equipment exagerate>exaggerate
excercise>exercise explaination>explanation facinating>fascinating firey>fiery fourty>forty freindly>friendly
futher>further genuinly>genuinely grammer>grammar gratefull>grateful harrass>harass higer>higher idenity>identity
incidently>incidentally inteligent>intelligent judgement>judgement lightening>lightening lonley>lonely managment>management
medecine>medicine minature>miniature morgage>mortgage nineth>ninth oportunity>opportunity origional>original
particurly>particularly peice>piece permenant>permanent personel>personnel potatos>potatoes practicaly>practically
presance>presence proffesional>professional promiss>promise propoganda>propaganda quater>quarter reciept>receipt
responsability>responsibility ridiculus>ridiculous sargent>sergeant scedule>schedule secratary>secretary
sensable>sensible serius>serious sevral>several simular>similar speciall>special strech>stretch sucess>success
suposed>supposed surley>surely temprature>temperature therfore>therefore thourough>thorough tonite>tonite
transfered>transferred twelth>twelfth unfortunatly>unfortunately usualy>usually vegtable>vegetable vehical>vehicle
visable>visible volenteer>volunteer wendesday>Wednesday wierdly>weirdly wory>worry brekfast>breakfast hosptial>hospital
airprot>airport freezign>freezing resturaunt>restaurant appontment>appointment delivary>delivery tommorows>tomorrow's
acutally>actually actualy>actually basicaly>basically shoudn't>shouldn't havent>haven't hasnt>hasn't arent>aren't
youve>you've theyve>they've couldve>could've"""
HELD_JOINED = """inmy>in my onmy>on my whenyou>when you forme>for me withyou>with you lastyear>last year thisweek>this week
nextto>next to outof>out of somuch>so much toomuch>too much howmuch>how much lotsof>lots of iwas>I was iwould>I would
whatis>what is whereis>where is tosee>to see didyou>did you couldyou>could you everyday>everyday goodluck>good luck
phonebnumber>phone number sobmuch>so much tonightvat>tonight at inbthe>in the withnyou>with you thisvweek>this week"""
HELD_KEEP = """Aoife Ciaran Eamon Tadhg Oisin Yusuf Fatima Ngozi Chidi Kwame Aiko Haruto Yuki Sanjay Deepika Anjali Ravi
Hamish Lachie Dougal Ewan Bronte Elke Imke Freya Ingrid Lars Sven Bjorn Dario Enzo Giulia Nico Thandi Zara Tyson Dustin
Coburg Footscray Dandenong Yarra Tullamarine Manly Coogee Engadine Penrith Mudgee Orange Bathurst Kiama Nowra Ulladulla
aioli burrata focaccia ciabatta pierogi banh kombucha kefir edamame miso udon soba gyoza bao
deadlifting podcasting refactor refactored changelog dropdown tooltip webhook webhooks localhost timestamp dataset
sleepover gobsmacked hangry glamping staycation mansplain doomscrolling binge binged unfollow retweet influencer
photobomb crowdfunding freelancing coworking hackathon"""

rows = []
def add(cat, prev, typed, want, offs=None):
    rows.append("\t".join([cat, prev, typed, want, offs or ""]))

for item in MISSPELT.split():
    typed, want = item.split(">")
    if want.endswith("_ftw"):
        continue
    if typed == want:
        add("keep", "the", typed, want)
    elif typed == "alot":
        add("joined", "thanks", typed, "a lot")
    else:
        add("misspelt", "", typed, want)
for line in JOINED.split("\n"):
    for typed, want in re.findall(r"(\w+)>((?:I|[a-z]+) [a-z]+)", line):
        add("joined", "", typed, want)
for item in HELD_MISSPELT.split():
    typed, want = item.split(">")
    add("held-keep" if typed == want else "held-misspelt", "", typed, want)
for line in HELD_JOINED.split("\n"):
    for typed, want in re.findall(r"(\w+)>((?:I|[a-z]+)(?: [a-z]+)?)", line):
        add("held-keep" if typed == want else "held-joined", "", typed, want)
for w in HELD_KEEP.split():
    add("held-keep", "the", w, w)
for w in CAPS:
    add("caps", "in", w, w[0].upper() + w[1:])
for w in KEEP:
    if w in ("netflix","spotify","youtube","instagram","tiktok","whatsapp","uber","airbnb","github","iphone","ipad","macbook","javascript"):
        continue
    add("keep", "the", w, w)
for s in SENTENCES:
    prev = "<s>"
    for tok in s.split():
        # "i" and i'm are meant to become capitals.
        if tok == "i" or tok.startswith("i'"):
            add("i", prev, tok, "I" + tok[1:])
        elif tok in ("sunday", "friday", "thursday", "perth", "japan"):
            pass
        else:
            add("sentence", prev, tok, tok)
        prev = tok

# Sloppy typing: words drawn by how common they are, touched off-centre.
KX, KY = {}, {}
for r, (row, off) in enumerate([("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)]):
    for i, ch in enumerate(row):
        KX[ch], KY[ch] = off + i, r
vocab = []
for line in open(words_path, encoding="utf-8"):
    p = line.split()
    if len(p) == 2 and p[0].isalpha() and 3 <= len(p[0]) <= 12:
        vocab.append((p[0], int(p[1])))
vocab = vocab[:8000]
names = [w for w, _ in vocab]
weights = [c ** 0.6 for _, c in vocab]

def touch(word, sx, sy):
    typed, offs = "", []
    for ch in word:
        x, y = KX[ch] + rng.gauss(0, sx), KY[ch] + rng.gauss(0, sy)
        hit = min(KX, key=lambda k: (KX[k] - x) ** 2 + (KY[k] - y) ** 2)
        typed += hit
        offs.append(f"{x - KX[hit]:.3f}:{y - KY[hit]:.3f}")
    return typed, " ".join(offs)

def pick():
    return rng.choices(names, weights)[0]

for label, sx, sy, n in [("touch-tidy", 0.18, 0.15, 500), ("touch-normal", 0.28, 0.22, 900), ("touch-sloppy", 0.36, 0.28, 600)]:
    for _ in range(n):
        w = pick()
        typed, offs = touch(w, sx, sy)
        add(label + ("-right" if typed == w else "-wrong"), "", typed, w, offs)
for kind in ("swap", "miss", "extra"):
    for _ in range(250):
        w = pick()
        while len(w) < 4:
            w = pick()
        i = rng.randrange(1, len(w) - 1)
        if kind == "swap":
            if w[i] == w[i + 1]:
                continue
            t = w[:i] + w[i + 1] + w[i] + w[i + 2:]
        elif kind == "miss":
            t = w[:i] + w[i + 1:]
        else:
            near = [k for k in KX if 0 < (KX[k] - KX[w[i]]) ** 2 + (KY[k] - KY[w[i]]) ** 2 < 1.4]
            t = w[:i + 1] + rng.choice(near) + w[i + 1:]
        if t != w:
            typed, offs = touch(t, 0.15, 0.12)
            add("slip-" + kind, "", typed, w, offs)

# Sloppy typing inside real sentences, where the previous word can help.
for s in SENTENCES:
    prev = "<s>"
    for tok in s.split():
        if tok.isalpha() and len(tok) >= 3:
            for _ in range(3):
                typed, offs = touch(tok, 0.3, 0.24)
                if typed != tok:
                    add("in-sentence-wrong", prev, typed, tok, offs)
        prev = tok

open(out_path, "w", encoding="utf-8").write("\n".join(rows) + "\n")
print(len(rows), "cases")
