import SwiftUI
import SwapCore

struct RootView: View {
    @Environment(SwapStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            Label("Practice mode · simulated swaps", systemImage: "flask")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.xs)
                .background(Color.boneDeep)
            if store.persistenceUnavailable {
                Label("Changes on this device won't be saved this session.", systemImage: "externaldrive.badge.exclamationmark")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.xs)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, Space.page)
                    .padding(.bottom, Space.xs)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            ZStack {
                if store.me == nil {
                    OnboardingView()
                        .transition(.opacity)
                } else {
                    MainTabs()
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .font(.system(.body, design: .rounded))
        .background(Color.bone.ignoresSafeArea())
        .motion(Motion.smooth, value: store.me?.id)
        .motion(Motion.smooth, value: store.persistenceUnavailable)
    }
}

struct MainTabs: View {
    @Environment(SwapStore.self) private var store
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.tab) {
            Tab("Home", systemImage: "point.topleft.down.to.point.bottomright.curvepath", value: AppTab.home) {
                HomeView()
            }
            Tab("Swaps", systemImage: "arrow.triangle.2.circlepath", value: AppTab.swaps) {
                SwapsView()
            }
            .badge(needsMyDecision ? 1 : 0)
            Tab("My item", systemImage: "shippingbox", value: AppTab.myItem) {
                MyItemView()
            }
            Tab("Wants", systemImage: "heart", value: AppTab.wants) {
                WantsView()
            }
        }
        .onChange(of: router.tab) { _, tab in
            if tab == .discover { router.tab = .wants }
        }
        .tint(.emerald)
        .sheet(isPresented: $router.showProfile) {
            ProfileView()
        }
        .sheet(isPresented: $router.showActivity) {
            ActivityView()
                .presentationDragIndicator(.visible)
        }
    }

    private var needsMyDecision: Bool {
        guard let me = store.me, let p = store.myActiveProposal, p.status == .awaiting else { return false }
        return p.decisions[me.id] == .pending
    }
}
