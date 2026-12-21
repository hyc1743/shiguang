import SwiftUI

struct CategoryMenuButton: View {
    let selectedCategory: MediaCategory
    let onSelectCategory: (MediaCategory) -> Void
    let onOpenBatchSize: () -> Void

    var body: some View {
        Menu {
            Picker(
                "照片分类",
                selection: Binding(
                    get: { selectedCategory },
                    set: { onSelectCategory($0) }
                )
            ) {
                ForEach(MediaCategory.photoMenuCategories) { category in
                    Label(category.displayName, systemImage: category.sfSymbol)
                        .tag(category)
                }
            }

            Divider()

            Button {
                onOpenBatchSize()
            } label: {
                Label("调整每组数量", systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selectedCategory.sfSymbol)
                    .font(.system(size: 13, weight: .semibold))
                Text(selectedCategory.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(DesignTokens.textSecondary)
            }
            .foregroundColor(DesignTokens.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassCapsule()
        }
        .accessibilityLabel("切换分类，当前为\(selectedCategory.displayName)")
    }
}
