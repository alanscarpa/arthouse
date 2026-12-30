import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failed += 1; print("FAILED line \(line): \(what)") }
}

// The log keeps nothing private.
for secret in ["Bearer abcdefghijklmnopqrstuvwx", "me.too@example.com", "sk_live_abcdefgh1234", "https://x.test/a.jpg?sig=SECRETSIG"] {
    let clean = LogText.clean("before \(secret) after")
    check(clean.hasPrefix("before ") && clean.hasSuffix(" after") && !clean.contains(secret), "left in: \(clean)")
}
check(LogText.newTapID().count == 12, "tap ID")

// How a photo fits a print.
let tall = PhotoFit.crop(photoWidth: 3000, photoHeight: 4000, shape: 12.0 / 16)
check(tall == PhotoFit.Crop(x: 0, y: 0, width: 1, height: 1), "same shape: nothing cut")
let wide = PhotoFit.crop(photoWidth: 4000, photoHeight: 2000, shape: 1, focusX: 0.9)
check(abs(wide.width - 0.5) < 1e-9 && abs(wide.x - 0.5) < 1e-9 && wide.height == 1, "the focus stops at the edge")
check(PhotoFit.dpi(photoWidth: 1200, photoHeight: 1600, crop: tall, inchesWide: 12, inchesHigh: 16) == 100, "dots per inch")
check(PhotoFit.quality(dpi: 85) == .tooSmall && PhotoFit.quality(dpi: 86) == .soft && PhotoFit.quality(dpi: 200) == .great, "quality steps")

check(PhotoFit.lookQuality(dpi: 66) == .good && PhotoFit.lookQuality(dpi: 60) == .tooSmall, "a made picture prints up to 18 x 24")

// Pictures in a row.
let middles = SetLayout.middles(widths: [10, 20, 10], gap: 2)
check(middles == [-17, 0, 17], "three in a row: \(middles)")
check(SetLayout.middles(widths: [8], gap: 2) == [0] && SetLayout.middles(widths: [], gap: 2).isEmpty, "one or none")

// Taste.
func piece(_ id: String, _ genre: String, _ tags: [String] = [], colors: [String] = ["#808080"], at: Double = 0, week: Int = 0, title: String? = nil) -> ArtPiece {
    ArtPiece(id: id, title: title ?? id, genre: genre, tags: tags, colors: colors, credit: nil, landscape: false, sizes: ["12x16"], width: 3, height: 4,
             view: URL(string: "https://x.test/v")!, thumb: URL(string: "https://x.test/t")!, addedAt: at, week: week)
}
let funny = (0..<8).map { piece("funny\($0)", "funny", ["dorm"], at: Double($0)) }
let calm = (0..<8).map { piece("calm\($0)", "abstract", ["bedroom"], at: Double(10 + $0), week: $0) }
let all = funny + calm

var taste = Taste()
check(taste.forYou(all, day: 1).map(\.id) == Taste.topThisWeek(all).map(\.id), "knows nothing yet: what others like")
check(Taste.topThisWeek(all).first?.id == "calm7", "most liked first")
check(taste.because(all).isEmpty, "no reason yet")
taste.learn(.hung, funny[0])
check(taste.knowsEnough, "one on the wall is enough")
let list = taste.forYou(all, day: 1)
check(Set(list.map(\.id)) == Set(all.map(\.id)) && list.count == all.count, "everything once")
check(list.prefix(4).allSatisfy { $0.genre == "funny" }, "their style first")
check(list[4].genre == "abstract", "the fifth is a wild card")
check(taste.forYou(all, day: 1) == list, "the same all day")
let because = taste.because(all)
check(because.count == 1 && because[0].title == "Because funny0" && !because[0].pieces.contains("funny0") && because[0].pieces.count == 7, "because: \(because)")
taste.learn(.notForMe, funny[1])
check(!taste.forYou(all, day: 1).contains { $0.id == "funny1" } && !taste.because(all)[0].pieces.contains("funny1"), "not for me goes away")
let saved = try! JSONDecoder().decode(Taste.self, from: JSONEncoder().encode(taste))
check(saved == taste, "kept between launches")

// Search, by title, genre, tag and color.
let red = piece("r", "abstract", colors: ["#e01020"], title: "Big Loud Dot")
check(Taste.find("loud red", in: all + [red]).map(\.id) == ["r"], "every word counts")
check(Taste.find("abst", in: all).count == 8 && Taste.find("dorm", genre: "abstract", in: all).isEmpty, "genre and tag")
check(Taste.genres(funny + [red]) == ["funny", "abstract"], "biggest genre first")

// Colors.
check(Tone(hex: "#e01020")?.name == "red" && Tone(hex: "#ffffff")?.name == "white" && Tone(hex: "#1030c0")?.name == "blue" && Tone(hex: "red") == nil, "color names")
let blue = piece("b", "x", colors: ["#1040c0"]), green = piece("g", "x", colors: ["#20a030"])
check(Taste.match(room: ["#2050d0"], in: [green, blue]).first?.id == "b", "a blue room gets blue")
let pixels: [UInt8] = Array(repeating: [250, 250, 250, 255], count: 3).flatMap { $0 } + [200, 10, 10, 255]
check(RoomColors.biggest(pixels, most: 2) == ["#fafafa", "#c80a0a"], "the room's colors")

print(failed == 0 ? "All good" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
