import SwiftUI

/// 演员卡：两部作品的海报并排，每张保持 2:3 不裁；只有一部作品时整张铺满。
/// 边缘和货架海报同一套（coverEdge），标题字号与其他卡片一致。
struct PerformerCollageCard: View {
    let group: PerformerGroup
    let width: CGFloat

    private var covers: [HomeMediaItem] { Array(group.collectionItems.prefix(2)) }
    /// 两张并排时每张的宽度；整体高度按它的 2:3 算
    private var halfWidth: CGFloat { (width - 2) / 2 }
    private var height: CGFloat { (halfWidth * 1.5).rounded() }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 2) {
                ForEach(covers) { item in
                    ArtworkView(urlString: item.posterURL, title: item.title)
                        .scaledToFill()
                        .frame(width: covers.count > 1 ? halfWidth : width, height: height)
                        .clipped()
                        .allowsHitTesting(false)
                }
            }
            .frame(width: width, height: height, alignment: .leading)
            .coverEdge()
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.scaled(14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(group.collectionItems.count) 部作品")
                    .font(.scaled(12))
                    .secondaryTextStyle()
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct PerformerGridView: View {
    let groups: [PerformerGroup]
    var body: some View {
        GeometryReader { proxy in
            let count = max(2, Int(proxy.size.width / 230))
            let width = floor((proxy.size.width - Theme.contentInset * 2 - CGFloat(count - 1) * 14) / CGFloat(count))
            DesignPage(eyebrow: "Collections", title: "演员合集", subtitle: "从你的片库里，重遇熟悉的面孔。") {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: 14), count: count), spacing: 24) {
                    ForEach(groups) { group in
                        PerformerNavigationLink(group: group) { PerformerCollageCard(group: group, width: width) }
                            .buttonStyle(PosterButtonStyle())
                    }
                }
            }
        }
        .navigationTitle("演员合集")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen("people")
    }
}
