import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failed += 1; print("FAILED line \(line): \(what)") }
}
func near(_ one: Double, _ two: Double) -> Bool { abs(one - two) < 0.0001 }

// The log keeps nothing private.
for secret in ["Bearer abcdefghijklmnopqrstuvwx", "me.too@example.com", "sk_live_abcdefgh1234", "https://x.test/a.jpg?sig=SECRETSIG"] {
    let clean = LogText.clean("before \(secret) after")
    check(clean.hasPrefix("before ") && clean.hasSuffix(" after") && !clean.contains(secret), "left in: \(clean)")
}
check(LogText.newTapID().count == 12, "tap ID")

// What we count carries nothing private.
let names = TrackEvent.allCases.map(\.rawValue)
check(Set(names).count == names.count, "every event has its own name")
for name in names {
    check(name.range(of: "^[a-z][a-z_]{0,39}$", options: .regularExpression) != nil, "Google takes this name: \(name)")
    check(!["firebase_", "google_", "ga_"].contains { name.hasPrefix($0) }, "not one of Google's own: \(name)")
}
let facts = TrackFacts.clean(["size": "12x16", "answer": true, "count": 4, "value": 39.0, "currency": "USD", "genre": "Me@example.com", "look": "on the moon with Sam", "name": "Sam", "photo": Data([1, 2])])
check(facts.count == 7 && facts["name"] == nil && facts["photo"] == nil, "facts nobody asked for are dropped: \(facts)")
check(facts["size"] as? String == "12x16" && facts["answer"] as? String == "yes" && facts["count"] as? String == "2 to 5" && facts["value"] as? Double == 39 && facts["currency"] as? String == "USD", "codes stay, amounts go in bands")
check(facts["genre"] as? String == "other" && facts["look"] as? String == "other", "anything typed becomes other")
check(TrackFacts.clean(["code": "NSURLErrorDomain -1001"])["code"] as? String == "NSURLErrorDomain -1001" && TrackFacts.clean(["code": "Sam's photo.jpg was not found"])["code"] as? String == "other", "an error's number, never its words")
check(TrackFacts.code("payment page not opened") == "payment-page-not-opened", "a step as a code")

// The help form.
check(SupportText.trimmed(" \n hi \n") == "hi" && SupportText.trimmed(" \n ").isEmpty, "nothing but spaces is empty")
check(SupportText.cut("hi") == "hi" && SupportText.cut(String(repeating: "a", count: 4_001)).count == 4_000, "long messages stop at 4,000 letters")
let families = SupportText.cut(String(repeating: "👨‍👩‍👧‍👦", count: 3_000))
check(families.utf16.count <= 8_000 && families.utf16.count > 7_980 && families.allSatisfy { $0 == "👨‍👩‍👧‍👦" }, "emoji stop where the server does, whole")

// How a photo fits a print.
let tall = PhotoFit.crop(photoWidth: 3000, photoHeight: 4000, shape: 12.0 / 16)
check(tall == PhotoFit.Crop(x: 0, y: 0, width: 1, height: 1), "same shape: nothing cut")
let wide = PhotoFit.crop(photoWidth: 4000, photoHeight: 2000, shape: 1, focusX: 0.9)
check(near(wide.width, 0.5) && near(wide.x, 0.5) && wide.height == 1, "the focus stops at the edge")
check(PhotoFit.dpi(photoWidth: 1200, photoHeight: 1600, crop: tall, inchesWide: 12, inchesHigh: 16) == 100, "dots per inch")
check(PhotoFit.quality(dpi: 85) == .tooSmall && PhotoFit.quality(dpi: 86) == .soft && PhotoFit.quality(dpi: 200) == .great, "quality steps")

check(PhotoFit.lookQuality(dpi: 66) == .good && PhotoFit.lookQuality(dpi: 60) == .tooSmall, "a made picture prints up to 18 x 24")

// Pictures in a row.
let middles = SetLayout.middles(widths: [10, 20, 10], gap: 2)
check(middles == [-17, 0, 17], "three in a row: \(middles)")
check(SetLayout.middles(widths: [8], gap: 2) == [0] && SetLayout.middles(widths: [], gap: 2).isEmpty, "one or none")

// Products.
check(Product.poster(["12x18", "16x24", "24x36"], upTo: 18).size.id == "16x24" && Product.poster(["24x36"], upTo: 12).size.id == "24x36", "a poster that fits")

// Sorting, on 17 pieces that never change. The numbers come from the design's own code, run on the same art.
let file = URL(fileURLWithPath: CommandLine.arguments[1])
let list = try! JSONDecoder().decode(ArtList.self, from: Data(contentsOf: file))
let engine = ArtEngine(list.art)
func of(_ id: String) -> ArtPiece { engine.by[id]! }
func ids(_ art: [ArtPiece]) -> [String] { art.map(\.id) }

check(near(engine.alike(of("bruh"), of("nope")), 0.725924) && near(engine.alike(of("no-cat"), of("long-day")), 0.414897) && near(engine.alike(of("detour"), of("wave-ink")), 0.235852), "how alike")
check(ids(engine.moreLike(of("no-cat"))) == ["horse-2-of-2", "5-mins-away", "long-day", "nope", "just-friends", "the-big-light", "bruh", "spacious", "the-chair", "quarter-turns", "checkered-ball", "wave-loud", "scream-ink", "wave-ink", "detour", "scream-loud"], "more like this")

var taste = Taste()
check(!taste.knowsEnough, "knows nothing yet")
engine.learn(&taste, .saved, "bruh")
engine.learn(&taste, .saved, "no-cat")
engine.learn(&taste, .saved, "the-big-light")
engine.learn(&taste, .passed, "wave-ink")
check(taste.knowsEnough && taste.likes == ["the-big-light", "no-cat", "bruh"], "likes, newest first")
check(near(engine.score(taste, of("nope")), 9.35266) && near(engine.score(taste, of("scream-ink")), 0.226029), "scores \(engine.score(taste, of("nope")))")
check(ids(engine.forYou(taste)) == ["no-cat", "nope", "horse-2-of-2", "bruh", "wave-ink", "5-mins-away", "spacious", "long-day"], "for you: \(ids(engine.forYou(taste)))")

// Swiping on the wall: more like the one they opened, every fifth a wild card.
var walked = ["no-cat"]
var wild: [Int] = []
while walked.count < 10, let next = engine.after(taste, anchor: of("no-cat"), shown: walked) {
    if next.why == .wild { wild.append(walked.count) } else { check(next.why == .like("no-cat"), "why it shows") }
    walked.append(next.piece.id)
}
check(walked == ["no-cat", "horse-2-of-2", "5-mins-away", "long-day", "wave-ink", "the-big-light", "nope", "bruh", "spacious", "scream-ink"] && wild == [4, 9], "the wall: \(walked) \(wild)")
check(engine.after(taste, anchor: of("no-cat"), shown: list.art.map(\.id)) == nil, "seen them all")

// The deck: ten, and nothing they already have.
let mine = ["bruh", "no-cat", "the-big-light"]
let deck = ids(engine.deck(taste, not: mine, 10))
check(deck == ["horse-2-of-2", "scream-loud", "wave-ink", "nope", "detour", "the-chair", "5-mins-away", "just-friends", "spacious", "long-day"], "the deck: \(deck)")
var tired = taste
for (at, id) in deck.enumerated() { tired.judged[id] = at + 1 }
let second = ids(engine.deck(tired, not: mine, 10))
check(second.count == 10 && Set(second).count == 10 && Set(second.prefix(4)).isDisjoint(with: deck + mine), "new ones first the next day: \(second)")
let vibe = engine.vibe(["bruh", "no-cat", "the-big-light", "nope"].map(of))
check(vibe?.mood == "loud" && vibe?.genres == ["Funny", "Words", "Retro"], "their vibe: \(String(describing: vibe))")
check(engine.vibe([]) == nil, "no yeps, no vibe")

engine.learn(&taste, .nah, "the-chair")
check(ids(engine.forYou(taste)) == ["no-cat", "nope", "horse-2-of-2", "bruh", "wave-ink", "spacious", "5-mins-away", "quarter-turns"] && !engine.blocked(taste, of("the-chair")), "a nope is soft: \(ids(engine.forYou(taste)))")
engine.learn(&taste, .notMyStyle, "horse-2-of-2")
check(engine.blocked(taste, of("horse-2-of-2")), "not my style goes away")
check(ids(engine.forYou(taste)) == ["nope", "bruh", "quarter-turns", "spacious", "wave-ink", "checkered-ball", "scream-loud", "detour"], "and so does what is close: \(ids(engine.forYou(taste)))")
check(engine.because(taste, of("nope"))?.id == "bruh", "because bruh")
let kept = try! JSONDecoder().decode(Taste.self, from: JSONEncoder().encode(taste))
check(kept == taste, "kept between launches")

// Rooms.
let dorm = RoomPalette(wall: "#ecebe9", accents: ["#ffd23f", "#ff4f8b", "#2f55d4", "#1fa37a"])
check(near(engine.fit(dorm, of("nope")), 0.166153) && Array(ids(engine.match(dorm)).prefix(6)) == ["the-big-light", "quarter-turns", "spacious", "scream-loud", "checkered-ball", "wave-loud"], "right for the dorm")
var pixels: [UInt8] = []
let paint: [[UInt8]] = [[236, 235, 233, 255], [255, 210, 63, 255], [47, 85, 212, 255], [120, 90, 70, 255]]
for y in 0..<16 {
    for x in 0..<16 {
        var which = 0
        if y >= 9 { which = x < 5 ? 1 : x < 9 ? 2 : 3 }
        pixels += paint[which]
    }
}
let read = RoomPalette.read(pixels)
check(read?.wall == "#ecebe9" && read?.accents.first == "#ffd23f", "a room's colors: \(String(describing: read))")
check(RoomPalette.read([1, 2, 3, 4]) == nil, "too little to read")

// Search.
let search = ArtSearch(engine)
check(Set(search.find("cats").exact) == ["no-cat"], "cats: \(search.find("cats"))")
check(search.find("blue abstract").exact.first == "checkered-ball", "two words: \(search.find("blue abstract"))")
let typo = search.find("abstrct")
check(typo.fixed == ["abstract"] && Set(typo.exact) == ["quarter-turns", "checkered-ball", "detour", "scream-loud"], "a typo: \(typo)")
let frog = search.find("frog")
check(frog.missing == ["frog"] && frog.exact.isEmpty && !frog.near.isEmpty, "no frog, but close: \(frog)")
check(search.find("puppy").exact == ["long-day"] && search.find("horse").exact == ["horse-2-of-2"], "ones we do have")
let cheap = search.find("something funny for the kitchen under $40")
check(cheap.under == 40 && Set(cheap.exact) == ["no-cat", "the-big-light"], "price and room: \(cheap)")
check(search.find("zzzzqq").exact.isEmpty && !search.find("zzzzqq").near.isEmpty, "never empty")
check(ArtSearch.steps("abstrct", "abstract") == 1 && ArtSearch.steps("teh", "the") == 1, "letters to change")

// Tap three.
var pick = PickThree(engine)
check(pick.shown == ["bruh", "wave-loud", "checkered-ball", "no-cat", "scream-loud", "the-chair", "the-big-light", "long-day", "nope"], "the first nine: \(pick.shown)")
var untouched = pick
untouched.refresh()
check(untouched.shown == ["scream-ink", "quarter-turns", "5-mins-away", "spacious", "just-friends", "detour", "horse-2-of-2", "wave-ink", "nope"], "nothing tapped, all new: \(untouched.shown)")
pick.tap("no-cat")
pick.tap("wave-loud")
pick.tap("scream-loud")
check(pick.isDone, "three is enough")
pick.tap("no-cat")
check(pick.toGo == 1 && !pick.isDone, "tap again to let go")
pick.refresh()
check(pick.shown == ["wave-ink", "wave-loud", "scream-ink", "5-mins-away", "scream-loud", "quarter-turns", "detour", "spacious", "just-friends"], "tapped ones stay where they are: \(pick.shown)")
pick.refresh()
check(pick.shown == ["checkered-ball", "wave-loud", "the-big-light", "long-day", "scream-loud", "bruh", "nope", "no-cat", "horse-2-of-2"], "the others before any comes back: \(pick.shown)")
pick.tap("bruh")
pick.tap("nope")
check(pick.picked == ["wave-loud", "scream-loud", "bruh", "nope"] && pick.taste.likes == ["nope", "bruh", "scream-loud", "wave-loud"], "more than three is fine")

// The art that comes with the app.
let starter = try! JSONDecoder().decode(ArtList.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
let there = Set(starter.art.map(\.id))
let folder = URL(fileURLWithPath: CommandLine.arguments[2]).deletingLastPathComponent()
check(there.count == starter.art.count && starter.art.count >= 30 && starter.rows.first?.id == "our-picks", "the starter art")
check(starter.art.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.view).path) }, "every picture is in the app")
check(starter.rows.allSatisfy { row in (row.pieces + (row.sets ?? []).flatMap { $0 }).allSatisfy { there.contains($0) } }, "rows only name art we have")
check(starter.art.allSatisfy { $0.sizes.contains("12x16") && $0.sizes.contains("18x24") }, "all in the sizes we sell")
let genres = Set(starter.art.flatMap(\.genres))
check(genres.isSubset(of: Set(Genre.all.map(\.id))), "genres with a tab: \(genres)")
check(PickThree(ArtEngine(starter.art)).shown.count == 9, "nine to tap")
let shelves = ArtEngine(starter.art).shelves(Taste())
check(shelves.map(\.id).prefix(2) == ["funny", "animals"], "cats come second: \(shelves.map(\.id))")
check(Set(shelves.map(\.cover.id)).count == shelves.count && shelves.allSatisfy { $0.cover.genres.contains($0.id) && $0.count >= 3 }, "each genre has its own cover")
check(shelves.allSatisfy { $0.cover.id == $0.genre.cover }, "and it is the one we chose")

// The line of genres always ends in a tab that is cut through, on every phone and at every text size.
let tabs = [77.0, 66, 93, 86, 69, 73, 66, 80, 61, 112, 66]
for bigger in [1.0, 1.1, 1.24] {
    for shown in stride(from: 190.0, through: 330, by: 1) {
        let widths = tabs.map { $0 * bigger }
        let extra = TabFit.extra(widths, gap: 8, lead: 4, shown: shown)
        let part = TabFit.cut(widths, extra: extra, gap: 8, lead: 4, shown: shown) ?? 0
        check((0.25...0.85).contains(part), "\(part) of a tab at the edge, \(shown) wide")
    }
}
check(TabFit.extra([60, 60], gap: 8, lead: 4, shown: 300) == 0, "nothing to hint at when they all fit")

print(failed == 0 ? "All good" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
