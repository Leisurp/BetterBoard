import Foundation

/// Hand-made word data that the frequency list can't provide.
enum Lexicon {
    struct Contraction {
        let display: String
        let count: Double
        /// The same letters also spell a real word ("its", "well", "were"), so this
        /// is offered in the suggestion bar but never applied automatically.
        let suggestOnly: Bool
    }

    /// The frequency list splits "don't" into "don" + "t", so contractions are added here
    /// (typing "dont" or "im" autocorrects to "don't" / "I'm", like Gboard and Apple).
    static let contractions: [Contraction] = [
        .init(display: "I'm", count: 4_000_000, suggestOnly: false),
        .init(display: "don't", count: 3_500_000, suggestOnly: false),
        .init(display: "it's", count: 3_000_000, suggestOnly: true),
        .init(display: "that's", count: 2_500_000, suggestOnly: false),
        .init(display: "you're", count: 1_800_000, suggestOnly: false),
        .init(display: "can't", count: 1_500_000, suggestOnly: false),
        .init(display: "I'll", count: 1_500_000, suggestOnly: true),
        .init(display: "what's", count: 1_200_000, suggestOnly: false),
        .init(display: "didn't", count: 1_200_000, suggestOnly: false),
        .init(display: "he's", count: 1_000_000, suggestOnly: false),
        .init(display: "I've", count: 900_000, suggestOnly: false),
        .init(display: "there's", count: 900_000, suggestOnly: false),
        .init(display: "let's", count: 900_000, suggestOnly: true),
        .init(display: "doesn't", count: 800_000, suggestOnly: false),
        .init(display: "we're", count: 800_000, suggestOnly: true),
        .init(display: "I'd", count: 700_000, suggestOnly: true),
        .init(display: "they're", count: 700_000, suggestOnly: false),
        .init(display: "she's", count: 700_000, suggestOnly: false),
        .init(display: "won't", count: 600_000, suggestOnly: false),
        .init(display: "isn't", count: 600_000, suggestOnly: false),
        .init(display: "wasn't", count: 500_000, suggestOnly: false),
        .init(display: "haven't", count: 500_000, suggestOnly: false),
        .init(display: "couldn't", count: 500_000, suggestOnly: false),
        .init(display: "you'll", count: 500_000, suggestOnly: false),
        .init(display: "we'll", count: 500_000, suggestOnly: true),
        .init(display: "wouldn't", count: 450_000, suggestOnly: false),
        .init(display: "you've", count: 400_000, suggestOnly: false),
        .init(display: "aren't", count: 300_000, suggestOnly: false),
        .init(display: "you'd", count: 300_000, suggestOnly: false),
        .init(display: "shouldn't", count: 250_000, suggestOnly: false),
        .init(display: "we've", count: 250_000, suggestOnly: false),
        .init(display: "where's", count: 250_000, suggestOnly: false),
        .init(display: "who's", count: 250_000, suggestOnly: false),
        .init(display: "here's", count: 250_000, suggestOnly: false),
        .init(display: "weren't", count: 200_000, suggestOnly: false),
        .init(display: "hasn't", count: 200_000, suggestOnly: false),
        .init(display: "they'll", count: 200_000, suggestOnly: false),
        .init(display: "he'll", count: 200_000, suggestOnly: true),
        .init(display: "it'll", count: 200_000, suggestOnly: false),
        .init(display: "hadn't", count: 150_000, suggestOnly: false),
        .init(display: "they've", count: 150_000, suggestOnly: false),
        .init(display: "we'd", count: 150_000, suggestOnly: true),
        .init(display: "he'd", count: 150_000, suggestOnly: false),
        .init(display: "ain't", count: 150_000, suggestOnly: false),
        .init(display: "they'd", count: 120_000, suggestOnly: false),
        .init(display: "she'll", count: 100_000, suggestOnly: true),
        .init(display: "she'd", count: 80_000, suggestOnly: true),
        .init(display: "how's", count: 80_000, suggestOnly: false),
        .init(display: "that'll", count: 80_000, suggestOnly: false),
        .init(display: "would've", count: 60_000, suggestOnly: false),
        .init(display: "could've", count: 50_000, suggestOnly: false),
        .init(display: "should've", count: 50_000, suggestOnly: false),
        .init(display: "o'clock", count: 50_000, suggestOnly: false),
        .init(display: "mustn't", count: 30_000, suggestOnly: false),
        .init(display: "y'all", count: 30_000, suggestOnly: false),
        .init(display: "needn't", count: 20_000, suggestOnly: false),
    ]

    /// Texting shorthand, Australian slang and brands that aren't in Apple's dictionary.
    /// Never auto-corrected.
    static let informal: Set<String> = Set("""
        lol lmao lmfao rofl omg omfg wtf wth btw idk idc imo imho tbh ngl brb gtg ttyl ily ilysm wyd wbu hbu
        rn fyi asap diy rsvp eta faq atm nvm jk ikr smh tfw fomo yolo tldr dm dms pm irl afk gg ez pls plz thx
        ty tysm np cya msg txt tmrw tmr tonite u ur r k kk yh ya yea yeh yep yup nah nope naw meh eh huh hmm mhm
        mm ugh oof ooh ooo aww yay woo woohoo phew haha hahaha hahahaha hehe heh lolz gonna wanna gotta kinda sorta
        dunno lemme gimme cuz coz cos tho thru til bf gf bff bday fam sus cringe bruh bro sis yeet vibe vibes
        vibey lowkey highkey legit deets recos rec recs congrats prolly obvs def defs defo tots totes whatevs
        arvo servo brekkie brekky bottlo maccas tradie tradies sparky chippy ute utes mozzie mozzies smoko sunnies
        esky footy bogan bogans ta doona trackies sanga snag snags bikkie bikkies chook chooks dunny ripper
        dinkum strewth galah drongo yobbo larrikin bloke sheila ambo ambos garbo postie firie firies muso
        rego vego avo avos cuppa barra snaggers bathers togs budgie bluey crikey hooroo straya aussie aussies
        app apps wifi emoji emojis selfie selfies podcast podcasts vlog vlogs blog blogs meme memes hashtag
        screenshot screenshots login signup backend frontend api apis url urls repo repos config async json
        html css sql ui ux ai gpt llm npm git linux ios vscode pdf pdfs gif gifs jpg png usb gps dvd dvds
        crypto bitcoin nft vegan latte chai matcha ramen pho kimchi tofu hummus halloumi gnocchi risotto aperol
        prosecco sriracha quinoa pilates cardio protein macros deadlift deadlifts squats reps creatine
        afl nrl nfl nba nbl ufc mma bbl ipl nsw qld covid vax rona centrelink medicare
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    /// Misspellings Apple's dictionary wrongly accepts.
    static let misspellings: [String: String] = [
        "seperate": "separate", "seperated": "separated", "seperating": "separating", "seperates": "separates",
        "accomodation": "accommodation", "accomodate": "accommodate", "truely": "truly", "wether": "whether",
        "alot": "a lot", "noone": "no one", "aswell": "as well", "infact": "in fact", "ofcourse": "of course",
        "incase": "in case", "eachother": "each other", "atleast": "at least",
    ]

    /// Names and nationalities Apple's dictionary also accepts in lowercase.
    private static let properNouns = """
        japan china english french german dutch irish welsh scottish greek brazil jewish muslim buddha soviet
        easter halloween thanksgiving august david daniel henry harry jimmy tony johnny tommy bobby jenny annie anna
        melbourne brisbane perth adelaide canberra hobart darwin geelong cairns queensland tasmania bondi
        wollongong parramatta toowoomba ballarat bendigo noosa uluru bunbury fremantle auckland zealand bali vietnam
        thailand singapore indonesia malaysia philippines fiji dubai portugal ireland scotland wales vegas
        joey josh jerry matt gordon greg molly kate alexander charlotte bruce nelson graham travis veronica miranda
        phoebe jessie carmen teresa bruno daphne connie cameron becky joe taylor lewis hector manhattan broadway batman
        """

    /// Words that always have their own capitals.
    static let casing: [String: String] = properNouns.split(whereSeparator: { $0.isWhitespace })
        .reduce(into: brands) { $0[String($1)] = $1.prefix(1).uppercased() + $1.dropFirst() }

    private static let brands: [String: String] = [
        "iphone": "iPhone", "iphones": "iPhones", "ipad": "iPad", "ipads": "iPads", "ipod": "iPod",
        "macbook": "MacBook", "imac": "iMac", "airpods": "AirPods", "facetime": "FaceTime", "imessage": "iMessage",
        "icloud": "iCloud", "youtube": "YouTube", "whatsapp": "WhatsApp", "tiktok": "TikTok", "github": "GitHub",
        "chatgpt": "ChatGPT", "paypal": "PayPal", "linkedin": "LinkedIn", "facebook": "Facebook",
        "instagram": "Instagram", "netflix": "Netflix", "spotify": "Spotify", "google": "Google", "airbnb": "Airbnb",
        "woolworths": "Woolworths", "bunnings": "Bunnings", "kmart": "Kmart", "tv": "TV", "tvs": "TVs", "usa": "USA", "cia": "CIA", "fbi": "FBI", "nasa": "NASA",
        "nsw": "NSW", "javascript": "JavaScript", "android": "Android", "uber": "Uber",
    ]

    /// Offensive words are never suggested or corrected *to* (Gboard's "Block offensive
    /// words"), but typing them yourself still works and they're never "corrected".
    static let blocked: Set<String> = [
        "fuck", "fucking", "fucked", "fucker", "fuckin", "fucks", "motherfucker",
        "shit", "shitty", "bullshit", "bitch", "bitches", "cunt", "dick", "dicks",
        "pussy", "cock", "asshole", "bastard", "slut", "whore", "fag", "faggot",
        "nigger", "nigga", "retard", "twat", "wanker", "dickhead", "prick",
    ]
}
