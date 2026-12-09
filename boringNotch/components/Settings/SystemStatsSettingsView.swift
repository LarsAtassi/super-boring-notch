//
//  SystemStatsSettingsView.swift
//  boringNotch
//
//  Settings → Stats.
//

import Defaults
import SwiftUI

struct SystemStatsSettings: View {
    @Default(.showSystemStatsPanel) private var showPanel
    @Default(.systemStatsMetrics) private var metrics
    @ObservedObject private var manager = SystemStatsManager.shared

    var body: some View {
        Form {
            Section {
                Toggle("Show the stats panel on Home", isOn: $showPanel)
            } header: {
                Text("Stats")
            } footer: {
                Text("Processor, graphics, memory, network and disk at a glance in the opened notch. The figures are read every two seconds while the panel is switched on, and not at all while it is off. The panel's position and width are set under Layout.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(SystemStatMetric.allCases) { metric in
                    Toggle(isOn: binding(for: metric)) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(metric.title)
                            Text(detail(for: metric))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(metric == .gpu && showPanel && !manager.reportsGPU)
                }
            } header: {
                Text("Lines")
            } footer: {
                Text("A narrow or short panel shows as many lines as fit, from the top of this list. Give it more columns under Layout to see graphs and fuller figures.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Stats")
    }

    private func detail(for metric: SystemStatMetric) -> String {
        switch metric {
        case .cpu:
            return "Share of all cores in use"
        case .gpu:
            return showPanel && !manager.reportsGPU
                ? "This Mac does not report a graphics load"
                : "Load on the graphics processor"
        case .memory:
            return "Memory in use; the colour follows memory pressure"
        case .network:
            return "Download and upload speed over Wi-Fi and Ethernet"
        case .disk:
            return "Space used on the startup disk"
        }
    }

    private func binding(for metric: SystemStatMetric) -> Binding<Bool> {
        Binding(
            get: { metrics.contains(metric) },
            set: { isOn in
                var chosen = Set(metrics)
                if isOn { chosen.insert(metric) } else { chosen.remove(metric) }
                // Stored in the fixed order, so the saved value reads the way
                // the panel draws it.
                metrics = SystemStatMetric.allCases.filter(chosen.contains)
            }
        )
    }
}
