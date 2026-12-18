#!/usr/bin/env swift
// 움직이는 인화(사진 칸만 반복해서 움직이는 영상)를 재생하지 않고 검증하는 도구.
//
// Claude Code 는 영상을 볼 수 없다. 이 스크립트는 영상을 프레임으로 풀어
// "인화지는 멈춰 있고 사진 칸만 움직이는가", "끝과 처음이 이음매 없이 이어지는가",
// "첫 프레임이 정지 미리보기 JPEG 와 같은가" 를 숫자(report.json)와
// 그림(contact-sheet.png · motion-map.png · seam.png · still-diff.png)으로 남긴다.
// 그림은 Read 도구로 열어 직접 확인한다.
//
// 사용법:
//   swift scripts/motion-print-inspect.swift <movie.mp4|mov>
//         [--layout <layout.json>] 앱이 영상 옆에 남긴 배치 파일. 아래 세 옵션을 한 번에 채운다.
//                                 {"moving": [[x,y,w,h], ...], "cellPeriods": [2.6, ...], "period": 5.2,
//                                  "still": "poster.jpg"}
//                                 cellPeriods 는 moving 칸마다의 반복 주기(초). 칸마다 자기 주기로 반복하는지 확인한다.
//                                 still 의 상대 경로는 JSON 파일 위치 기준. 명령줄 옵션이 있으면 그쪽이 우선한다.
//         [--moving x,y,w,h]...   움직여야 하는 사진 칸(출력 픽셀 좌표, 좌상단 원점). 여러 번 줄 수 있다.
//         [--still <still.jpg>]   첫 프레임과 비교할 정지 미리보기 JPEG
//         [--period <초>]         반복 주기. 주어지면 i 번째와 i+주기 프레임이 같은지 확인한다.
//         [--out <폴더>]          결과 폴더(기본: <영상 이름>-inspect, 영상 옆)
//         [--sheet <장수>]        contact sheet 에 넣을 프레임 수(기본 8)
//         [--scale <배율>]        분석 해상도 축소 배율(기본 4 → 1080×1920 을 270×480 으로)
//         [--strict]              점검 하나라도 실패하면 종료 코드 1
//
// 종료 코드: 0 = 실행 완료(--strict 이면 모든 점검 통과), 1 = 점검 실패(--strict), 2 = 입력 오류.

import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - 옵션

struct Options {
    var movie: URL
    var still: URL?
    var moving: [CGRect] = []
    /// `moving` 과 같은 순서의 칸 주기(초). 배치 파일에서만 받는다.
    var cellPeriods: [Double] = []
    var period: Double?
    var out: URL
    var sheetCount = 8
    var scale = 4
    var strict = false
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("motion-print-inspect: \(message)\n".utf8))
    exit(2)
}

func parseOptions() -> Options {
    var args = Array(CommandLine.arguments.dropFirst())
    guard !args.isEmpty, !args.contains("-h"), !args.contains("--help") else {
        print("""
        usage: swift scripts/motion-print-inspect.swift <movie> [--layout layout.json]
                     [--moving x,y,w,h]... [--still still.jpg]
                     [--period seconds] [--out dir] [--sheet n] [--scale n] [--strict]
        """)
        exit(args.isEmpty ? 2 : 0)
    }
    var movie: URL?
    var options = Options(movie: URL(fileURLWithPath: "/"), out: URL(fileURLWithPath: "/"))
    var out: URL?
    var layout: URL?
    while !args.isEmpty {
        let arg = args.removeFirst()
        func value() -> String {
            guard !args.isEmpty else { fail("\(arg) 다음에 값이 필요합니다") }
            return args.removeFirst()
        }
        switch arg {
        case "--moving":
            let parts = value().split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 4, parts[2] > 0, parts[3] > 0 else { fail("--moving 은 x,y,w,h 형식입니다") }
            options.moving.append(CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3]))
        case "--layout": layout = URL(fileURLWithPath: value())
        case "--still": options.still = URL(fileURLWithPath: value())
        case "--period":
            guard let seconds = Double(value()), seconds > 0 else { fail("--period 는 양수(초)입니다") }
            options.period = seconds
        case "--out": out = URL(fileURLWithPath: value())
        case "--sheet":
            guard let count = Int(value()), (1...24).contains(count) else { fail("--sheet 는 1~24 입니다") }
            options.sheetCount = count
        case "--scale":
            guard let scale = Int(value()), (1...8).contains(scale) else { fail("--scale 은 1~8 입니다") }
            options.scale = scale
        case "--strict": options.strict = true
        default:
            guard !arg.hasPrefix("--"), movie == nil else { fail("알 수 없는 인자: \(arg)") }
            movie = URL(fileURLWithPath: arg)
        }
    }
    guard let movie else { fail("영상 경로가 필요합니다") }
    options.movie = movie
    if let layout {
        guard let data = try? Data(contentsOf: layout),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            fail("배치 파일을 읽을 수 없습니다: \(layout.path)")
        }
        if options.moving.isEmpty, let cells = json["moving"] as? [[Double]] {
            options.moving = cells.map { cell in
                guard cell.count == 4, cell[2] > 0, cell[3] > 0 else { fail("moving 은 [x,y,w,h] 배열입니다") }
                return CGRect(x: cell[0], y: cell[1], width: cell[2], height: cell[3])
            }
        }
        if options.period == nil, let period = json["period"] as? Double, period > 0 { options.period = period }
        if let periods = json["cellPeriods"] as? [Double], periods.count == options.moving.count,
           periods.allSatisfy({ $0 > 0 }) {
            options.cellPeriods = periods
        }
        if options.still == nil, let still = json["still"] as? String {
            options.still = still.hasPrefix("/") ? URL(fileURLWithPath: still)
                : layout.deletingLastPathComponent().appendingPathComponent(still)
        }
    }
    options.out = out ?? movie.deletingLastPathComponent()
        .appendingPathComponent(movie.deletingPathExtension().lastPathComponent + "-inspect", isDirectory: true)
    return options
}

// MARK: - 분석용 프레임

/// 축소한 RGBA8 비트맵. 영상 프레임과 JPEG 를 모두 같은 sRGB 수치 공간에 놓고 비교한다.
struct Frame {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    func image() -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func render(_ image: CGImage, width: Int, height: Int) -> Frame {
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    pixels.withUnsafeMutableBytes { raw in
        let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: sRGB,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        // JPEG 는 내장 프로필에서 sRGB로 변환되고, 영상 프레임은 이미 sRGB 수치로 들어온다.
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return Frame(width: width, height: height, pixels: pixels)
}

let colorContext = CIContext(options: [.cacheIntermediates: false])

/// 재생기처럼 영상의 색 태그(BT.709 등)를 해석해 sRGB 수치로 옮긴다.
/// 디코더가 내준 바이트를 그대로 sRGB로 읽으면 BT.709 영상이 정지 인화보다 어둡게 측정된다.
func frame(from buffer: CVPixelBuffer, scale: Int) -> Frame {
    let source = CIImage(cvPixelBuffer: buffer)
    guard let image = colorContext.createCGImage(source, from: source.extent, format: .RGBA8, colorSpace: sRGB) else {
        fail("프레임 색을 변환할 수 없습니다")
    }
    return render(image, width: max(1, Int(source.extent.width) / scale), height: max(1, Int(source.extent.height) / scale))
}

/// 픽셀마다 RGB 채널 차이의 최댓값(0~255).
@inline(__always) func delta(_ a: [UInt8], _ b: [UInt8], _ i: Int) -> Int {
    max(abs(Int(a[i]) - Int(b[i])), abs(Int(a[i + 1]) - Int(b[i + 1])), abs(Int(a[i + 2]) - Int(b[i + 2])))
}

struct Histogram {
    var bins = [Int](repeating: 0, count: 256)
    var count = 0
    var sum = 0
    var maximum = 0

    mutating func add(_ value: Int) {
        bins[value] += 1
        count += 1
        sum += value
        maximum = max(maximum, value)
    }

    var mean: Double { count == 0 ? 0 : Double(sum) / Double(count) }

    func percentile(_ p: Double) -> Int {
        guard count > 0 else { return 0 }
        let target = Int((Double(count) * p).rounded(.up))
        var seen = 0
        for (value, n) in bins.enumerated() {
            seen += n
            if seen >= target { return value }
        }
        return 255
    }
}

func compare(_ a: Frame, _ b: Frame, where include: ((Int, Int) -> Bool)? = nil) -> Histogram {
    var histogram = Histogram()
    for y in 0..<a.height {
        for x in 0..<a.width where include?(x, y) ?? true {
            histogram.add(delta(a.pixels, b.pixels, (y * a.width + x) * 4))
        }
    }
    return histogram
}

func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }

// MARK: - 그림 출력

func writePNG(_ image: CGImage, to url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fail("PNG 를 만들 수 없습니다: \(url.path)") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fail("PNG 를 쓰지 못했습니다: \(url.path)") }
}

/// 여러 프레임을 가로로 이어 붙이거나 격자로 배치한다. 칸 사이 회색 8px.
func sheet(_ frames: [Frame], columns: Int) -> CGImage {
    let gap = 8
    let cellW = frames[0].width, cellH = frames[0].height
    let rows = (frames.count + columns - 1) / columns
    let width = columns * cellW + (columns + 1) * gap
    let height = rows * cellH + (rows + 1) * gap
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(gray: 0.45, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for (index, frame) in frames.enumerated() {
        let column = index % columns, row = index / columns
        // CGContext 는 좌하단 원점이다. 첫 행이 위에 오도록 뒤집는다.
        let x = gap + column * (cellW + gap)
        let y = height - (gap + row * (cellH + gap)) - cellH
        context.draw(frame.image(), in: CGRect(x: x, y: y, width: cellW, height: cellH))
    }
    return context.makeImage()!
}

func amplifiedDifference(_ a: Frame, _ b: Frame, gain: Int = 4) -> Frame {
    var out = a
    for i in stride(from: 0, to: a.pixels.count, by: 4) {
        let value = UInt8(min(255, delta(a.pixels, b.pixels, i) * gain))
        out.pixels[i] = value; out.pixels[i + 1] = value; out.pixels[i + 2] = value
    }
    return out
}

/// 첫 프레임을 어둡게 깔고, 첫 프레임에서 가장 많이 달라진 정도를 붉은색→노란색으로 칠한다.
/// --moving 사각형은 초록 선으로 겹친다. 사각형 밖에 색이 있으면 고정돼야 할 곳이 움직인 것이다.
func motionMapImage(base: Frame, motion: [Int], rects: [CGRect], scale: Int) -> CGImage {
    var out = base
    for p in 0..<(base.width * base.height) {
        let i = p * 4
        let luma = (Int(base.pixels[i]) * 3 + Int(base.pixels[i + 1]) * 6 + Int(base.pixels[i + 2])) / 10
        let dim = UInt8(luma * 35 / 100)
        let m = motion[p]
        if m >= 6 {
            let heat = min(255, m * 4)
            out.pixels[i] = 255
            out.pixels[i + 1] = UInt8(max(0, heat - 128) * 2 > 255 ? 255 : max(0, heat - 128) * 2)
            out.pixels[i + 2] = 0
        } else {
            out.pixels[i] = dim; out.pixels[i + 1] = dim; out.pixels[i + 2] = dim
        }
    }
    let image = out.image()
    let context = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
    context.setStrokeColor(CGColor(red: 0.1, green: 0.9, blue: 0.3, alpha: 1))
    context.setLineWidth(1)
    for rect in rects {
        let r = CGRect(x: rect.minX / CGFloat(scale), y: CGFloat(base.height) - rect.maxY / CGFloat(scale),
                       width: rect.width / CGFloat(scale), height: rect.height / CGFloat(scale))
        context.stroke(r.insetBy(dx: 0.5, dy: 0.5))
    }
    return context.makeImage()!
}

// MARK: - 실행

let options = parseOptions()
guard FileManager.default.fileExists(atPath: options.movie.path) else { fail("영상이 없습니다: \(options.movie.path)") }
try? FileManager.default.createDirectory(at: options.out, withIntermediateDirectories: true)

let asset = AVURLAsset(url: options.movie, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
guard let track = try await asset.loadTracks(withMediaType: .video).first else { fail("영상 트랙이 없습니다") }
let duration = try await asset.load(.duration).seconds
let naturalSize = try await track.load(.naturalSize)
let transform = try await track.load(.preferredTransform)
let nominalFPS = Double(try await track.load(.nominalFrameRate))
let audioTracks = try await asset.loadTracks(withMediaType: .audio)
var container: [String: Any] = [
    "durationSeconds": round2(duration),
    "width": Int(naturalSize.width), "height": Int(naturalSize.height),
    "nominalFPS": round2(nominalFPS),
    "audioTrackCount": audioTracks.count,
    "preferredTransformIsIdentity": transform.isIdentity,
]
if let description = try await track.load(.formatDescriptions).first {
    let fourCC = CMFormatDescriptionGetMediaSubType(description)
    let bytes = [24, 16, 8, 0].map { UInt8((fourCC >> $0) & 0xff) }
    container["codec"] = String(bytes: bytes, encoding: .ascii) ?? "\(fourCC)"
    func ext(_ key: CFString) -> String? {
        CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
    }
    container["colorPrimaries"] = ext(kCMFormatDescriptionExtension_ColorPrimaries) ?? "untagged"
    container["transferFunction"] = ext(kCMFormatDescriptionExtension_TransferFunction) ?? "untagged"
    container["yCbCrMatrix"] = ext(kCMFormatDescriptionExtension_YCbCrMatrix) ?? "untagged"
}

let reader = try AVAssetReader(asset: asset)
let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
])
output.alwaysCopiesSampleData = false
guard reader.canAdd(output) else { fail("영상을 읽을 수 없습니다") }
reader.add(output)
guard reader.startReading() else { fail("영상을 읽을 수 없습니다: \(reader.error?.localizedDescription ?? "")") }
var frames: [Frame] = []
var times: [Double] = []
while let sample = output.copyNextSampleBuffer() {
    guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
    times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
    frames.append(autoreleasepool { frame(from: buffer, scale: options.scale) })
}
guard reader.status == .completed, frames.count >= 2 else {
    fail("프레임을 끝까지 읽지 못했습니다(\(frames.count)장): \(reader.error?.localizedDescription ?? "")")
}
container["decodedFrameCount"] = frames.count
let fps = nominalFPS > 0 ? nominalFPS : Double(frames.count) / max(duration, 0.001)

let first = frames[0], last = frames[frames.count - 1]
let pixelCount = first.width * first.height
let scale = CGFloat(options.scale)

// 움직임 지도: 픽셀마다 첫 프레임에서 가장 많이 달라진 값.
var motion = [Int](repeating: 0, count: pixelCount)
for frame in frames.dropFirst() {
    for p in 0..<pixelCount {
        let d = delta(first.pixels, frame.pixels, p * 4)
        if d > motion[p] { motion[p] = d }
    }
}

// 사각형 안/밖. 축소 보간과 색차 번짐을 피하려고 경계 바깥 2칸(출력 기준 2×배율 px)은 어느 쪽에도 넣지 않는다.
let band: CGFloat = 2
func region(_ x: Int, _ y: Int) -> Int { // 1 = 움직임 칸, 0 = 고정, -1 = 경계
    let point = CGPoint(x: (CGFloat(x) + 0.5) * scale, y: (CGFloat(y) + 0.5) * scale)
    for rect in options.moving {
        if rect.insetBy(dx: band * scale, dy: band * scale).contains(point) { return 1 }
        if rect.insetBy(dx: -band * scale, dy: -band * scale).contains(point) { return -1 }
    }
    return 0
}
var regionMap = [Int](repeating: 0, count: pixelCount)
if !options.moving.isEmpty {
    for y in 0..<first.height { for x in 0..<first.width { regionMap[y * first.width + x] = region(x, y) } }
}

var metrics: [String: Any] = [:]
var checks: [[String: Any]] = []
func check(_ name: String, _ pass: Bool, _ detail: String) {
    checks.append(["name": name, "pass": pass, "detail": detail])
}

// 고정 영역과 움직임 칸.
if !options.moving.isEmpty {
    var still = Histogram()
    for frame in frames.dropFirst() {
        for p in 0..<pixelCount where regionMap[p] == 0 { still.add(delta(first.pixels, frame.pixels, p * 4)) }
    }
    var moving = Histogram()
    for p in 0..<pixelCount where regionMap[p] == 1 { moving.add(motion[p]) }
    metrics["staticRegion"] = ["meanDiff": round2(still.mean), "p999Diff": still.percentile(0.999), "maxDiff": still.maximum]
    metrics["movingRegion"] = ["meanOfMaxDiff": round2(moving.mean), "p50OfMaxDiff": moving.percentile(0.5)]
    check("인화지·글자가 멈춰 있음", still.percentile(0.999) <= 8,
          "사각형 밖 p99.9 차이 \(still.percentile(0.999)) ≤ 8 (압축 잡음 허용)")
    check("사진 칸이 실제로 움직임", moving.mean >= 2,
          "사각형 안 최대 변화의 평균 \(round2(moving.mean)) ≥ 2")
}

// 사각형을 주지 않았으면 움직인 범위를 찾아 알려 준다.
var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1, movingPixels = 0
for y in 0..<first.height {
    for x in 0..<first.width where motion[y * first.width + x] >= 16 {
        movingPixels += 1
        minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
    }
}
metrics["detectedMotion"] = movingPixels == 0 ? ["fraction": 0] : [
    "fraction": round2(Double(movingPixels) / Double(pixelCount)),
    "boundsInOutputPixels": [minX * options.scale, minY * options.scale,
                             (maxX - minX + 1) * options.scale, (maxY - minY + 1) * options.scale],
]

// 반복 이음매: 마지막 → 첫 프레임에서 "눈에 띄게 바뀐 픽셀의 비율"이 평소 한 프레임 사이의 비율과 비슷해야 한다.
// 평균 차이는 키프레임마다 생기는 압축 잡음에 휘둘려서(완벽한 루프도 2배 이상 나온다) 쓰지 않는다.
// --moving 을 주면 사진 칸 안만 센다. 고정 영역의 문제는 위 점검이 따로 잡는다.
let changeThreshold = 12
func changedFraction(_ a: Frame, _ b: Frame) -> Double {
    var changed = 0, total = 0
    for p in 0..<pixelCount where options.moving.isEmpty || regionMap[p] == 1 {
        total += 1
        if delta(a.pixels, b.pixels, p * 4) > changeThreshold { changed += 1 }
    }
    return total == 0 ? 0 : Double(changed) / Double(total)
}
func round4(_ value: Double) -> Double { (value * 10_000).rounded() / 10_000 }
var steps: [Double] = []
for index in 1..<frames.count { steps.append(changedFraction(frames[index - 1], frames[index])) }
let sortedSteps = steps.sorted()
let p90Step = sortedSteps[min(sortedSteps.count - 1, Int(Double(sortedSteps.count) * 0.9))]
let seam = changedFraction(last, first)
let seamRatio = seam / max(p90Step, 0.001)
metrics["loop"] = ["stepChangedFractionMedian": round4(sortedSteps[sortedSteps.count / 2]),
                   "stepChangedFractionP90": round4(p90Step),
                   "seamChangedFraction": round4(seam), "seamRatio": round2(seamRatio)]
check("끝과 처음이 이어짐", seamRatio <= 2,
      "마지막→첫 프레임에서 바뀐 픽셀 \(round4(seam)) / 평소(p90) \(round4(p90Step)) = \(round2(seamRatio)) ≤ 2")
// 영상 중간의 장면 전환(필름의 클립 경계를 넘은 구간)을 찾아 알려 준다.
let cuts = steps.indices.filter { steps[$0] > max(p90Step * 4, 0.05) }.map { index in
    ["frame": index + 1, "seconds": round2(times[index + 1]), "changedFraction": round4(steps[index])] as [String: Any]
}
metrics["suspectedCuts"] = cuts
check("중간에 장면이 끊기지 않음", cuts.isEmpty, cuts.isEmpty ? "없음" : "\(cuts.count)곳 — report.json 의 suspectedCuts")

// 주기: i 번째와 i+주기 프레임이 같아야 한다(저장 길이 = 주기의 정수 배).
if let period = options.period {
    let k = Int((period * fps).rounded())
    if k > 0, k < frames.count {
        var worst = 0
        for index in 0..<(frames.count - k) { worst = max(worst, compare(frames[index], frames[index + k]).percentile(0.99)) }
        metrics["period"] = ["frames": k, "worstP99Diff": worst,
                             "lengthIsWholeCycles": frames.count % k == 0]
        check("주기마다 같은 장면", worst <= 8, "i 와 i+\(k) 프레임 p99 차이 최댓값 \(worst) ≤ 8")
        check("저장 길이가 주기의 정수 배", frames.count % k == 0, "\(frames.count)프레임 ÷ \(k)")
    } else if k == frames.count {
        // 영상이 한 바퀴뿐이면 뒤 바퀴와 비교할 수 없다. 끝→처음이 이어지는지는 "끝과 처음이 이어짐"이 본다.
        metrics["period"] = ["frames": k, "lengthIsWholeCycles": true]
        check("주기마다 같은 장면", true, "영상이 한 바퀴(\(k)프레임)라 끝과 처음 이음매로 확인")
        check("저장 길이가 주기의 정수 배", true, "\(frames.count)프레임 ÷ \(k)")
    } else {
        check("주기마다 같은 장면", false, "주기 \(period)초(\(k)프레임)가 영상보다 깁니다")
    }
}

// 칸마다의 주기: 칸 안에서 i 번째와 i+칸 주기 프레임이 같아야 한다. 칸 주기가 영상 한 바퀴보다 짧으면
// 칸이 한 바퀴 안에서 여러 번 돈다. 반 주기만큼 민 차이(halfShiftMaxP99Diff)는 참고값이다. 거의 멈춘
// Live Photo 는 작게 나오므로 합격 기준으로 쓰지 않는다.
for (index, (rect, seconds)) in zip(options.moving, options.cellPeriods).enumerated() {
    let k = Int((seconds * fps).rounded())
    let inside = rect.insetBy(dx: band * scale, dy: band * scale)
    let include: (Int, Int) -> Bool = { x, y in
        inside.contains(CGPoint(x: (CGFloat(x) + 0.5) * scale, y: (CGFloat(y) + 0.5) * scale))
    }
    let name = "칸 \(index + 1)"
    guard k > 0, k < frames.count else {
        check("\(name)이 자기 주기마다 같은 장면", false, "주기 \(seconds)초(\(k)프레임)가 영상보다 깁니다")
        continue
    }
    var worst = 0
    for i in 0..<(frames.count - k) { worst = max(worst, compare(frames[i], frames[i + k], where: include).percentile(0.99)) }
    var cell: [String: Any] = ["frames": k, "worstP99Diff": worst]
    check("\(name)이 자기 주기마다 같은 장면", worst <= 8, "칸 안 i 와 i+\(k) 프레임 p99 차이 최댓값 \(worst) ≤ 8")
    let half = k / 2
    if half > 0, half < frames.count {
        var largest = 0
        for i in 0..<(frames.count - half) {
            largest = max(largest, compare(frames[i], frames[i + half], where: include).percentile(0.99))
        }
        cell["halfShiftMaxP99Diff"] = largest
    }
    var cells = metrics["cellPeriods"] as? [[String: Any]] ?? []
    cells.append(cell)
    metrics["cellPeriods"] = cells
}

// 정지 미리보기와 첫 프레임.
if let stillURL = options.still {
    guard let source = CGImageSourceCreateWithURL(stillURL as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("정지 사진을 읽을 수 없습니다") }
    if image.width * Int(naturalSize.height) != image.height * Int(naturalSize.width) {
        check("첫 프레임 = 정지 미리보기", false, "비율이 다릅니다: 사진 \(image.width)×\(image.height), 영상 \(Int(naturalSize.width))×\(Int(naturalSize.height))")
    } else {
        let stillFrame = render(image, width: first.width, height: first.height)
        let difference = compare(stillFrame, first)
        metrics["still"] = ["meanDiff": round2(difference.mean), "p99Diff": difference.percentile(0.99)]
        check("첫 프레임 = 정지 미리보기", difference.mean <= 4 && difference.percentile(0.99) <= 24,
              "평균 \(round2(difference.mean)) ≤ 4, p99 \(difference.percentile(0.99)) ≤ 24")
        writePNG(sheet([stillFrame, first, amplifiedDifference(stillFrame, first)], columns: 3),
                 to: options.out.appendingPathComponent("still-diff.png"))
    }
}

// 형식.
let width = Int(naturalSize.width), height = Int(naturalSize.height)
check("출력 크기", width == 1080 && (height == 1920 || height == 1350), "\(width)×\(height) (1080×1920 또는 1080×1350)")
check("30fps", abs(fps - 30) < 0.01, "nominal \(round2(fps))")
check("프레임 수 = 길이 × 30", abs(Double(frames.count) - duration * 30) <= 1, "\(frames.count) vs \(round2(duration * 30))")
// 인스타그램 스토리는 영상 길이만큼 보이므로 저장 영상은 5초 이상이다(MotionLoop.minimumLength).
check("5초 이상", frames.count >= 150, "\(frames.count)프레임(\(round2(Double(frames.count) / 30))초) ≥ 150")
check("소리 없음", audioTracks.isEmpty, "오디오 트랙 \(audioTracks.count)개")
check("회전 없음", transform.isIdentity, "preferredTransform \(transform)")
let tags = ["colorPrimaries", "transferFunction", "yCbCrMatrix"].map { container[$0] as? String ?? "untagged" }
check("H.264 · BT.709", container["codec"] as? String == "avc1" && tags.allSatisfy { $0 == "ITU_R_709_2" },
      "\(container["codec"] ?? "?") · \(tags.joined(separator: " / "))")

// 그림.
let picks = (0..<options.sheetCount).map { i in
    options.sheetCount == 1 ? 0 : Int((Double(i) * Double(frames.count - 1) / Double(options.sheetCount - 1)).rounded())
}
writePNG(sheet(picks.map { frames[$0] }, columns: min(4, picks.count)), to: options.out.appendingPathComponent("contact-sheet.png"))
writePNG(motionMapImage(base: first, motion: motion, rects: options.moving, scale: options.scale),
         to: options.out.appendingPathComponent("motion-map.png"))
writePNG(sheet([last, first, amplifiedDifference(last, first)], columns: 3), to: options.out.appendingPathComponent("seam.png"))

let report: [String: Any] = [
    "movie": options.movie.path,
    "container": container,
    "analysis": ["scale": options.scale, "width": first.width, "height": first.height,
                 "contactSheetFrames": picks, "contactSheetSeconds": picks.map { round2(times[$0]) }],
    "metrics": metrics,
    "checks": checks,
]
let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
try json.write(to: options.out.appendingPathComponent("report.json"))

let failed = checks.filter { ($0["pass"] as? Bool) != true }
for item in checks {
    print("\((item["pass"] as? Bool) == true ? "PASS" : "FAIL")  \(item["name"]!) — \(item["detail"]!)")
}
print("결과: \(options.out.path)/ (report.json · contact-sheet.png · motion-map.png · seam.png\(options.still == nil ? "" : " · still-diff.png"))")
exit(options.strict && !failed.isEmpty ? 1 : 0)
