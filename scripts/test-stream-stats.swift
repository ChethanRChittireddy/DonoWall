import SwiftUI

// swiftc mac/StreamStats.swift scripts/test-stream-stats.swift -o .build/test-stream-stats
@main
struct StreamStatsTests {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let en = Locale(identifier:"en_US")
        let now = Date(timeIntervalSince1970:1_800_000_000)
        let counts:[Int?] = [nil,-1,0,1,999,1000,1234,99949,999949,999950,1000000,12456789,999999999,Int.max]
        let expected:[String?] = [nil,nil,"0","1","999","1K","1.2K","99.9K","999.9K","1M","1M","12.5M","1B"]
        for (value,want) in zip(counts,expected) {
            let got = StreamStats.count(value,locale:en)
            precondition(got == want,"\(String(describing:value)) gave \(String(describing:got))")
        }
        let durations = [-1,0,59,60,3599,3600,86399,86400,359999,360000,3600000,31536000]
        let times:[String?] = [nil,"<1m","<1m","1m","59m","1h 0m","23h 59m","24h 0m","99h 59m","100h 0m","1000h 0m","8760h 0m"]
        for (seconds,want) in zip(durations,times) {
            let start = now.addingTimeInterval(-Double(seconds))
            precondition(StreamStats.uptime(from:start,at:now) == want)
        }
        print("PASS count and elapsed time boundaries")
        var cases = 0
        for id in ["en_US","de_DE","ja_JP","fr_FR","ar_EG"] {
            let locale = Locale(identifier:id)
            for count in counts {
                for seconds in durations {
                    let stats = StreamStats(viewers:count,start:now.addingTimeInterval(-Double(seconds)),now:now)
                        .environment(\.locale,locale)
                    let renderer = ImageRenderer(content:stats)
                    for width in [4,18,28,42,55,72,94,130,170] {
                        renderer.proposedSize = ProposedViewSize(width:CGFloat(width),height:12)
                        let size = renderer.nsImage?.size ?? .zero
                        precondition(size.width <= CGFloat(width) && size.height <= 14,"\(id) \(width) \(size)")
                        if width >= 28 { precondition(size.width > 0,"missing status") }
                        cases += 1
                    }
                }
            }
        }
        print("PASS \(cases) SwiftUI layout cases")
        if let output = CommandLine.arguments.dropFirst().first {
            let samples = [942,999949,999950,12456789,999999999]
            let preview = Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:10) {
                ForEach(samples,id:\.self) { count in
                    GridRow {
                        ForEach([130,80,48,28],id:\.self) { width in
                            StreamStats(viewers:count,start:now.addingTimeInterval(-3603540),now:now)
                                .frame(width:CGFloat(width),height:12,alignment:.leading)
                                .background(.gray.opacity(0.15))
                        }
                    }
                }
            }.padding().background(Color.black).environment(\.colorScheme,.dark)
            let image = ImageRenderer(content:preview)
            image.scale = 3
            try NSBitmapImageRep(cgImage:image.cgImage!).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:output))
        }
    }
}
