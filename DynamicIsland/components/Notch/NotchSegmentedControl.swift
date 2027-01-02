//
//  NotchSegmentedControl.swift
//  DynamicIsland
//
//  A small segmented control for the notch: the shape of macOS's own (a
//  rounded track with the chosen segment raised in it), drawn in SwiftUI
//  because AppKit's dims its labels and ignores the first click in a panel
//  that never becomes the key window, as the notch's doesn't.
//

import SwiftUI

struct NotchSegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let segments: [(value: Value, title: String)]

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(segments, id: \.value) { segment in
                let isSelected = segment.value == selection
                Button {
                    withAnimation(.smooth(duration: 0.25)) { selection = segment.value }
                } label: {
                    Text(segment.title)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.white.opacity(isSelected ? 1 : 0.6))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 20)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(.white.opacity(0.2))
                                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                                    .matchedGeometryEffect(id: "selection", in: namespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .fixedSize()
    }
}
