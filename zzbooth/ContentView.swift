import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            CameraView()
                .navigationTitle("zzbooth")
        }
    }
}

#Preview {
    ContentView()
}
