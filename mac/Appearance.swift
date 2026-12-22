import SwiftUI

enum AppearanceMode: String, CaseIterable {
    case auto = "Auto", light = "Light", dark = "Dark"
    var appearance: NSAppearance? {
        self == .auto ? nil : NSAppearance(named:self == .light ? .aqua : .darkAqua)
    }
    @MainActor var isLight: Bool {
        self == .auto ? NSApp.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .aqua : self == .light
    }
}

enum ChatTheme: String, CaseIterable {
    case light = "Light", dark = "Dark"
    case linen = "Linen", mist = "Mist"
    case latte = "Catppuccin Latte", frappe = "Catppuccin Frappé", macchiato = "Catppuccin Macchiato", mocha = "Catppuccin Mocha"
    case tokyo = "Tokyo Night", gruvbox = "Gruvbox", rose = "Rosé Pine"

    var palette: ChatPalette {
        switch self {
        case .light: return ChatPalette(0xFAFAFB,0x202124,[0x007466,0xA54D10,0xB12E58,0x0067AC,0x835C00,0x7141AC],light:true)
        case .dark: return ChatPalette(0x181818,0xE8E8E8,[0x72DAC7,0xFFB586,0xFF95AB,0x80CAFF,0xE5CB7A,0xC5A3FA])
        case .linen: return ChatPalette(0xFAF4E8,0x44362A,[0x206453,0x994622,0xAD3054,0x165788,0x805513,0x703E88],light:true)
        case .mist: return ChatPalette(0xECF6F5,0x193C42,[0x006A59,0x994622,0xAC3155,0x135E8F,0x785210,0x634099],light:true)
        case .latte: return ChatPalette(0xEFF1F5,0x4C4F69,[0x047465,0xA94A10,0xB3244C,0x185CB9,0x885800,0x7736BC],light:true)
        case .frappe: return ChatPalette(0x303446,0xC6D0F5,[0x81C8BE,0xEF9F76,0xE78284,0x8CAAEE,0xE5C890,0xCA9EE6])
        case .macchiato: return ChatPalette(0x24273A,0xCAD3F5,[0x8BD5CA,0xF5A97F,0xED8796,0x8AADF4,0xEED49F,0xC6A0F6])
        case .mocha: return ChatPalette(0x1E1E2E,0xCDD6F4,[0x94E2D5,0xFAB387,0xF38BA8,0x89B4FA,0xF9E2AF,0xCBA6F7])
        case .tokyo: return ChatPalette(0x1A1B26,0xC0CAF5,[0x73DACA,0xFF9E64,0xF7768E,0x7AA2F7,0xE0AF68,0xBB9AF7])
        case .gruvbox: return ChatPalette(0x282828,0xEBDBB2,[0x8EC07C,0xFE8019,0xFB7062,0x83A598,0xFABD2F,0xD3869B])
        case .rose: return ChatPalette(0x191724,0xE0DEF4,[0x9CCFD8,0xEBBCBA,0xEB6F92,0x9CCFD8,0xF6C177,0xC4A7E7])
        }
    }
}

struct ChatPalette {
    let background, body: NSColor
    let names, quiet: [NSColor]
    let light: Bool
    init(_ base:Int,_ text:Int,_ colors:[Int],light:Bool = false) {
        func rgb(_ n:Int) -> NSColor {
            NSColor(srgbRed:CGFloat(n >> 16)/255,green:CGFloat(n >> 8 & 255)/255,blue:CGFloat(n & 255)/255,alpha:1)
        }
        self.light = light
        background = rgb(base)
        body = rgb(text)
        names = colors.map(rgb)
        quiet = names.map { NSColor(calibratedHue:$0.hueComponent,saturation:light ? 0.28 : 0.17,brightness:light ? 0.39 : 0.72,alpha:1) }
    }
}

private struct Landscape: View {
    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            LinearGradient(colors:[Color(red:0.18,green:0.36,blue:0.86),.cyan,.mint],startPoint:.topLeading,endPoint:.bottomTrailing)
            ForEach(0..<3) { i in
                Ellipse().fill([Color.indigo,.blue,Color(red:0.05,green:0.18,blue:0.51)][i])
                    .frame(width:w*1.6,height:h*1.35)
                    .rotationEffect(.degrees(i == 1 ? 12 : -14))
                    .offset(x:i == 1 ? -w*0.56 : -w*0.08,y:h*(0.24+Double(i)*0.23))
            }
        }.clipped()
    }
}

private struct ThemeTile: View {
    let theme: AppearanceMode
    let selected: Bool
    private func miniature(_ dark:Bool) -> some View {
        Landscape().overlay {
            VStack(spacing:5) {
                HStack(spacing:3) {
                    ForEach([Color.red,.yellow,.green],id:\.self) { color in Circle().fill(color).frame(width:5,height:5) }
                    Spacer()
                }
                ForEach(0..<2) { i in
                    HStack(spacing:3) {
                        Capsule().fill(i == 0 ? Color.blue : .purple).frame(width:i == 0 ? 16 : 12)
                        Capsule().fill((dark ? Color.white : .black).opacity(0.44))
                    }.frame(height:3).padding(.trailing,i == 0 ? 2 : 14)
                }
            }.padding(6).background(dark ? Color(white:0.14) : Color(white:0.98),in:RoundedRectangle(cornerRadius:6))
             .shadow(radius:3,y:2).padding(.horizontal,11).padding(.top,8)
        }
    }
    var body: some View {
        VStack(spacing:6) {
            miniature(theme == .dark)
                .overlay { if theme == .auto { miniature(true).mask { HStack(spacing:0) { Color.clear; Color.black } } } }
                .frame(width:83,height:58).clipShape(RoundedRectangle(cornerRadius:8))
                .padding(3).overlay(RoundedRectangle(cornerRadius:11).strokeBorder(selected ? Color.accentColor : .clear,lineWidth:2.5))
            Text(theme.rawValue).font(.callout).foregroundStyle(selected ? .primary : .secondary)
        }.accessibilityElement(children:.ignore).accessibilityLabel(theme.rawValue)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ThemeSettings: View {
    @ObservedObject var prefs: Preferences
    @Environment(\.accessibilityReduceTransparency) private var reduced
    var body: some View {
        Section {
            HStack {
                Text("Color scheme")
                Spacer()
                ForEach(AppearanceMode.allCases,id:\.self) { theme in
                    Button { prefs.theme = theme } label: { ThemeTile(theme:theme,selected:prefs.theme == theme) }
                        .buttonStyle(.plain).contentShape(Rectangle())
                }
            }
        }
        Section("Overlay") {
            Toggle(isOn:$prefs.overlay) {
                Text("Overlay mode")
                Text("⌥⌘O to toggle. Option-drag to move.")
            }
            if reduced {
                Toggle(isOn:$prefs.translucentOverlay) {
                    Text("Allow translucency in overlay")
                    Text("Reduce Transparency is on. Only this overlay will change.")
                }
            }
            VStack(alignment:.leading,spacing:9) {
                Landscape().frame(height:90).overlay {
                    VStack(alignment:.leading,spacing:4) {
                        ForEach(0..<2) { i in
                            HStack(spacing:4) {
                                Text(i == 0 ? "miso:" : "nova:").fontWeight(.medium).foregroundStyle(Color(nsColor:prefs.palette.quiet[i]))
                                Text(i == 0 ? "that was frame perfect" : "one more run 🙌").foregroundStyle(Color(nsColor:prefs.palette.body))
                            }
                        }
                    }.padding(.horizontal,18).padding(.vertical,11)
                        .background { OverlaySurface(prefs:prefs) }
                }.clipShape(RoundedRectangle(cornerRadius:10))
                HStack {
                    Text("Background opacity")
                    Slider(value:$prefs.overlayOpacity,in:0.25...0.95,step:0.05).labelsHidden().accessibilityLabel("Overlay background opacity")
                    Text(prefs.overlayOpacity,format:.percent.precision(.fractionLength(0))).monospacedDigit().frame(width:40,alignment:.trailing)
                }.disabled(reduced && !prefs.translucentOverlay)
            }
        }
    }
}

// Cover the traffic-light gutter as well as the channel controls. The backing
// color gives the material the same palette even when the window is inactive.
struct ChannelBarSurface: View {
    let palette: ChatPalette
    @Environment(\.accessibilityReduceTransparency) private var reduced
    var body: some View {
        let base = Color(nsColor: palette.background)
        Rectangle().fill(base).overlay {
            if reduced {
                Color(nsColor: palette.body).opacity(0.045)
            } else if #available(macOS 26, *) {
                Color.clear.glassEffect(.clear.tint(base.opacity(0.3)), in: Rectangle())
            } else {
                Rectangle().fill(.ultraThinMaterial).opacity(0.25)
            }
        }
        .allowsHitTesting(false)
    }
}

struct OverlaySurface: View {
    @ObservedObject var prefs: Preferences
    @Environment(\.accessibilityReduceTransparency) private var reduced
    private let shape = RoundedRectangle(cornerRadius:16,style:.continuous)
    var body: some View {
        let tint = Color(nsColor:prefs.palette.background)
        let opacity = prefs.overlayOpacity
        if reduced {
            shape.fill(tint.opacity(prefs.translucentOverlay ? opacity : 1))
                .overlay(shape.strokeBorder(.white.opacity(0.16)))
        }
        else if #available(macOS 26, *) {
            shape.fill(tint.opacity(opacity)).glassEffect(.clear,in:shape)
        } else {
            shape.fill(.ultraThinMaterial).overlay(shape.fill(tint.opacity(opacity)))
        }
    }
}

struct PaletteSettings: View {
    @ObservedObject var prefs: Preferences
    private func shelf(_ title:String, light:Bool, selection:Binding<ChatTheme>) -> some View {
        Section {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:4),spacing:12) {
                    ForEach(ChatTheme.allCases.filter { $0.palette.light == light },id:\.self) { choice in
                        let selected = selection.wrappedValue == choice
                        let colors = choice.palette
                        Button { selection.wrappedValue = choice } label: {
                            VStack(spacing:6) {
                                VStack(alignment:.leading,spacing:8) {
                                    HStack {
                                        Text("Aa").font(.system(size:19,weight:.semibold)).foregroundStyle(Color(nsColor:colors.body))
                                        Spacer()
                                        Text("@").font(.system(size:14,weight:.bold)).foregroundStyle(Color(nsColor:colors.names[3]))
                                    }
                                    HStack(spacing:-1) {
                                        ForEach(colors.names.indices,id:\.self) { i in
                                            Circle().fill(Color(nsColor:colors.names[i])).frame(width:12,height:12)
                                        }
                                    }
                                }.padding(8).background(Color(nsColor:colors.background),in:RoundedRectangle(cornerRadius:10))
                                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(.primary.opacity(0.12)))
                                .padding(3).overlay(RoundedRectangle(cornerRadius:13).strokeBorder(selected ? Color.accentColor : .clear,lineWidth:2.5))
                                Text(choice.rawValue.replacingOccurrences(of:"Catppuccin ",with:""))
                                    .font(.caption).fontWeight(selected ? .semibold : .regular)
                                    .foregroundStyle(selected ? .primary : .secondary)
                            }
                        }.buttonStyle(.plain).help(choice.rawValue).accessibilityLabel(choice.rawValue)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
            }.padding(.vertical,3)
        } header: {
            HStack {
                Text(title)
                if prefs.palette.light == light { Text("Active").foregroundStyle(.secondary).font(.caption) }
                Spacer()
                Text(selection.wrappedValue.rawValue).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    var body: some View {
        Form {
            shelf("Light mode",light:true,selection:$prefs.lightTheme)
            shelf("Dark mode",light:false,selection:$prefs.darkTheme)

        }.formStyle(.grouped)
    }
}
