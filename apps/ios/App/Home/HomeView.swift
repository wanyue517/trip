import SwiftUI

struct HomeView: View {
    @Binding var draft: String
    let showFootprints: () -> Void
    @State private var speech = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        AppScaffold {
            AppHeader(title: "旅行", subtitle: "规划行程，记录旅途")
            hero
            AppSection(title: "旅程示例") { SampleRouteCard() }
            AppSection(title: "旅行足迹") {
                AppCard {
                    VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                        AppText("还没有到访记录", role: .card)
                        AppButton(title: "查看足迹", icon: "arrow.right", variant: .quiet, action: showFootprints)
                    }
                }
            }
        }
        .navigationDestination(isPresented: $speech) {
            SpeechProbeView(onUseDraft: { draft = $0 })
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: TripTheme.Space.small))
                : AnyLayout(HStackLayout(alignment: .center, spacing: TripTheme.Space.small))
            layout {
                VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                    AppText("下一站，想去哪？", role: .headline)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("home-trip-question")
                    AppText("想到哪里、玩几天，先记下一段旅行想法。", color: TripTheme.Palette.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                AIVoiceButton { speech = true }
            }
            NavigationLink(draft.isEmpty ? "开始规划" : "继续编辑草稿") {
                DraftPreviewView(draft: $draft)
            }
            .buttonStyle(AppActionStyle(variant: .primary, large: true))
        }
        .padding(TripTheme.Space.gutter)
        .background {
            RoundedRectangle(cornerRadius: TripTheme.Radius.hero).fill(TripTheme.Palette.heroWash)
                .overlay(alignment: .topTrailing) { HeroRouteDecoration().padding(.top, TripTheme.Space.small) }
                .clipShape(RoundedRectangle(cornerRadius: TripTheme.Radius.hero))
        }
    }
}

private struct HeroRouteDecoration: View {
    var body: some View {
        Canvas { context, size in
            let width = size.width, height = size.height
            let start = CGPoint(x: width * 0.26, y: height * 0.85)
            let end = CGPoint(x: width * 0.92, y: height * 0.20)
            var path = Path()
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: width * 0.90, y: height * 0.95),
                          control2: CGPoint(x: width * 0.46, y: height * 0.09))
            context.stroke(path, with: .color(TripTheme.Palette.action.opacity(0.22)),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 6]))
            for point in [start, end] {
                let marker = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
                context.fill(Path(ellipseIn: marker), with: .color(TripTheme.Palette.action.opacity(0.25)))
            }
        }
        .frame(width: 164, height: 150)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SampleRouteCard: View {
    @State private var showsRoute = false

    var body: some View {
        AppCard(padding: TripTheme.Space.gutter) {
            VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
                AppTag(text: "示例行程", positive: true)
                AppText("成都 → 乐山", role: .card)
                AppText("两站 · 周末短途", role: .caption, color: TripTheme.Palette.secondaryText)
                AppButton(title: "查看示例节点", icon: "arrow.right", variant: .secondary) {
                    showsRoute = true
                }
            }
        }
        .sheet(isPresented: $showsRoute) {
            AppSheet(title: "示例路线") {
                Label("成都", systemImage: "1.circle").font(.body)
                Label("乐山", systemImage: "2.circle").font(.body)
            }
        }
    }
}

private struct DraftPreviewView: View {
    @Binding var draft: String

    var body: some View {
        AppScaffold {
            AppTextArea(title: "旅行需求", placeholder: "例如，成都出发，去乐山玩两天", value: $draft)
            AppSection(title: "路线示例") { SampleRouteCard() }
        }
        .navigationTitle("旅行草稿")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}
