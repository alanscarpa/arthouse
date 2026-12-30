//
//  WallTestScreen.swift
//

import ARKit
import SwiftUI

struct WallTestScreen: View {
    @StateObject private var model = WallTestModel()
    @State private var showRuns = false
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            // The crosshair has to sit on the exact middle of the camera view, not of the safe area.
            CameraView(model: model)
                .overlay { Crosshair() }
                .ignoresSafeArea()
            VStack(spacing: 8) {
                top
                Spacer()
                bottom
            }
            .padding(.horizontal, 12)
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            model.start()
        }
        .onDisappear { model.stop() }
        .sheet(isPresented: $showRuns) { RunsList(model: model) }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { typing = false }
            }
        }
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Wall test \(AppInfo.version)").font(.headline)
                Spacer()
                Button("Runs (\(model.runs.count))") { showRuns = true }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(model.methods) { method in
                        Button(method.title) { model.method = method }
                            .buttonStyle(.borderedProminent)
                            .tint(method == model.method ? .green : .gray)
                    }
                }
            }
            if model.phoneHasLaser {
                Toggle("Act like a non-Pro iPhone", isOn: $model.noLaser)
            }
            if model.method == .floorLine {
                Toggle("Two taps", isOn: $model.twoFloorTaps)
            }
            if model.method == .knownLength {
                field("Its length, inches", $model.knownInches)
            }
            Text(model.status).font(.caption.monospacedDigit())
        }
        .panel()
    }

    private var bottom: some View {
        VStack(spacing: 8) {
            Text(model.prompt).font(.body.bold()).multilineTextAlignment(.center)
            if !model.reading.isEmpty {
                Text(model.reading).font(.callout.monospacedDigit()).multilineTextAlignment(.center)
            }
            if model.hasWall, !model.isMarking {
                HStack {
                    field("Marks apart", $model.marksInches)
                    Button("Check marks") { typing = false; model.startMarks() }
                }
                HStack {
                    field("Tape, inches", $model.tapeInches)
                    Button("Save distance") { typing = false; model.saveTapeDistance() }
                }
                Picker("Print", selection: $model.sizeIndex) {
                    Text("12x16").tag(0)
                    Text("24x36").tag(1)
                }
                .pickerStyle(.segmented)
            }
            HStack {
                Button("Start over") { model.clearPrint() }.buttonStyle(.bordered)
                Button(model.mainButtonTitle) { typing = false; model.mainButton() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
        .panel()
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(title)
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)
                .focused($typing)
        }
        .font(.callout)
    }
}

private struct CameraView: UIViewRepresentable {
    let model: WallTestModel
    func makeUIView(context: Context) -> ARSCNView { model.sceneView }
    func updateUIView(_ view: ARSCNView, context: Context) {}
}

private struct Crosshair: View {
    var body: some View {
        ZStack {
            Rectangle().frame(width: 40, height: 1)
            Rectangle().frame(width: 1, height: 40)
        }
        .foregroundStyle(.green)
        .shadow(color: .black, radius: 1)
        .allowsHitTesting(false)
    }
}

private struct RunsList: View {
    @ObservedObject var model: WallTestModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.runs.reversed()) { run in
                VStack(alignment: .leading) {
                    Text(run.summary)
                    Text("\(run.laserReadingsOn ? "laser on" : "laser off") · \(run.phone) · iOS \(run.system)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Runs")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    if !model.runs.isEmpty {
                        ShareLink(items: [WallLog.shared.csvFile, WallLog.shared.logFile])
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Delete all runs", role: .destructive) { model.deleteRuns() }
                }
            }
        }
    }
}

private extension View {
    func panel() -> some View {
        padding(12)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(.white)
    }
}
