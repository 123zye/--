import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            MapScreen()
                .tabItem {
                    Label("地图", systemImage: "map.fill")
                }
            RouteScreen()
                .tabItem {
                    Label("路线", systemImage: "arrow.triangle.branch")
                }
            PlaceSearchScreen()
                .tabItem {
                    Label("地点", systemImage: "magnifyingglass")
                }
            SettingsScreen()
                .tabItem {
                    Label("设置", systemImage: "slider.horizontal.3")
                }
        }
        .tint(Theme.accent)
    }
}
