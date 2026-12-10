import SwiftUI

struct PlaceSearchScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                completionsSection
                resultsSection
                favoritesSection
                if let error = model.search.errorText {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Theme.amber)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("地点")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索地点或地址"
            )
            .onChange(of: query) { _, newValue in
                model.search.update(query: newValue, bias: model.engine.sample?.position)
            }
            .onSubmit(of: .search) {
                model.search.search(query)
            }
            .overlay(alignment: .top) {
                if model.search.isSearching {
                    ProgressView()
                        .tint(Theme.accent)
                        .padding(.top, 8)
                }
            }
        }
    }

    @ViewBuilder
    private var completionsSection: some View {
        if !model.search.completions.isEmpty {
            Section("联想") {
                ForEach(model.search.completions, id: \.self) { completion in
                    Button {
                        query = completion.title
                        model.search.resolve(completion)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(completion.title)
                                .font(.subheadline)
                                .foregroundStyle(.white)
                            if !completion.subtitle.isEmpty {
                                Text(completion.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(Theme.dimText)
                                    .lineLimit(1)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        if !model.search.results.isEmpty {
            Section("结果") {
                ForEach(model.search.results) { hit in
                    PlaceRow(hit: hit)
                }
            }
        }
    }

    private var favoritesSection: some View {
        Section {
            if model.favorites.isEmpty {
                Text("还没有收藏。地图上点好位置后，点右侧的书签按钮。")
                    .font(.footnote)
                    .foregroundStyle(Theme.dimText)
            }
            ForEach(model.favorites) { place in
                Button {
                    model.teleport(to: place.position)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name)
                                .font(.subheadline)
                                .foregroundStyle(.white)
                            Text(place.position.display)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.dimText)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "location.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.dimText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        model.favorites.removeAll { $0.id == place.id }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        } header: {
            Text("收藏")
        }
    }
}

private struct PlaceRow: View {
    let hit: PlaceHit
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.title)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                Text(hit.subtitle)
                    .font(.caption2)
                    .foregroundStyle(Theme.dimText)
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                Button {
                    model.teleport(to: hit.position)
                } label: {
                    Label("传送", systemImage: "arrow.up.right")
                }
                Button {
                    model.addWaypoint(at: hit.position, name: hit.title)
                } label: {
                    Label("加航点", systemImage: "mappin.and.ellipse")
                }
                Button {
                    model.saveFavorite(name: hit.title, position: hit.position)
                } label: {
                    Label("收藏", systemImage: "bookmark")
                }
            }
            .font(.caption)
            .buttonStyle(.bordered)
            .tint(Theme.accent)
        }
        .padding(.vertical, 2)
    }
}
