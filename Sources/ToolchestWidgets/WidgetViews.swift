// The look of Toolchest's desktop widgets, kept apart from the WidgetKit plumbing.
import AppIntents
import SwiftUI
import WidgetKit

struct KeepAwakeWidgetView: View {
    let state: WidgetIPC.State?
    var interactive = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: on ? "cup.and.heat.waves.fill" : "cup.and.saucer")
                    .font(.system(size: 22, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(on ? Look.accent : Look.secondary)
                    .contentTransition(.symbolEffect(.replace))
                Spacer()
                if interactive, state?.keepAwakeAvailable == true {
                    Toggle(isOn: on, intent: SetKeepAwakeIntent(value: !on)) {
                        Text(on ? "On" : "Off")
                    }
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
                }
            }
            Spacer(minLength: 0)
            Text("Keep Awake")
                .font(Look.font(13, .medium))
            Group {
                if state == nil {
                    Text("Open Toolchest to use this widget.")
                } else if state?.keepAwakeAvailable == false {
                    Text("Turn on Keep Awake in Toolchest.")
                } else if on, let until = state?.keepAwakeUntil {
                    Text(until, style: .timer).monospacedDigit()
                } else if on {
                    Text("Until turned off")
                } else {
                    Text("Mac sleeps normally")
                }
            }
            .font(Look.font(11))
            .foregroundStyle(Look.secondary)
        }
        .foregroundStyle(Look.text)
        .tint(Look.accent)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keep Awake, \(on ? "on" : "off")")
    }

    private var on: Bool { state?.keepAwakeOn ?? false }
}

struct AudioWidgetView: View {
    let state: WidgetIPC.State?
    var interactive = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: state?.outputSymbol ?? "speaker.wave.2")
                    .font(.system(size: 22, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(Look.text)
                Spacer()
                if interactive, state?.micAvailable == true {
                    Button(intent: SetMicMuteIntent(value: !(state?.micMuted ?? false))) {
                        Image(systemName: state?.micMuted == true ? "mic.slash.fill" : "mic.fill")
                            .foregroundStyle(state?.micMuted == true ? Look.accent : Look.text)
                            .frame(width: 30, height: 30)
                            .background(Look.surface, in: .circle)
                            .overlay(Circle().stroke(Look.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(state?.micMuted == true ? "Unmute microphone" : "Mute microphone")
                }
            }
            Spacer(minLength: 0)
            Text(state?.outputName ?? "No output")
                .font(Look.font(13, .medium))
                .lineLimit(2)
            HStack(spacing: 4) {
                Image(systemName: state?.micMuted == true ? "mic.slash" : "mic")
                Text(state?.inputName ?? (state == nil ? "Open Toolchest to use this widget." : "No input"))
                    .lineLimit(1)
            }
            .font(Look.font(11))
            .foregroundStyle(Look.secondary)
        }
        .foregroundStyle(Look.text)
        .tint(Look.accent)
        .accessibilityElement(children: .contain)
    }
}
