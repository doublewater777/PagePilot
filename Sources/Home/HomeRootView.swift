import SwiftUI

struct HomeRootView: View {
    @ObservedObject var viewModel: HomeViewModel
    weak var delegate: HomeModuleDelegate?

    var body: some View {
        HomeView(viewModel: viewModel, delegate: delegate)
    }
}
