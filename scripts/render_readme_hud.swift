#!/usr/bin/env swift
import AppKit
import SwiftUI
import ImageIO

// Render the Cue state illustrations used by both READMEs.
// Usage: swift scripts/render_readme_hud.swift [output.png]
struct Cue: View {
    let state: String
    let ink = Color(red: 0.08, green: 0.08, blue: 0.08)
    let red = Color(red: 0.79, green: 0.16, blue: 0.16)
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(ink.opacity(0.2)).offset(x: 4, y: 4)
            RoundedRectangle(cornerRadius: 9).fill(Color(red: 1, green: 0.992, blue: 0.973)).overlay(RoundedRectangle(cornerRadius: 9).stroke(ink, lineWidth: 3))
            Rectangle().fill(red).frame(height: 4).offset(y: -17)
            HStack(spacing: 7) {
                ForEach(0..<2) { _ in
                    if state == "Done" {
                        Text("⌃").font(.system(size: 17, weight: .bold)).foregroundStyle(ink)
                    } else {
                        Ellipse().fill(ink).frame(width: 9, height: 12).overlay(alignment: .topTrailing) { Circle().fill(.white).frame(width: 4.4, height: 4.4).offset(x: -1, y: 2) }
                    }
                }
            }.offset(y: 5)
        }.frame(width: 46, height: 58).rotationEffect(.degrees(state == "Acting" ? 5 : -6))
    }
}
struct Showcase: View {
    let states = ["Ready", "Listening", "Thinking", "Acting", "Needs You", "Done"]
    var body: some View {
        VStack(spacing: 24) {
          HStack {
            Cue(state: "Listening").scaleEffect(0.7).frame(width: 42, height: 48)
            VStack(alignment: .leading) {
              Text("Cue · Listening…").font(.system(size: 14, weight: .bold))
              Text("Ready to help").font(.system(size: 11)).foregroundStyle(.gray)
            }
            Spacer()
            Text("Seamless Ink Notch").font(.system(size: 10, weight: .bold)).foregroundStyle(.red)
          }.foregroundStyle(.white).padding(.horizontal, 20).frame(height: 72).background(.black).clipShape(RoundedRectangle(cornerRadius: 14))
          HStack(spacing: 14) {
            ForEach(states, id: \.self) { state in
                VStack(spacing: 12) {
                    Cue(state: state).overlay(alignment: .topTrailing) {
                        Image(systemName: state == "Listening" ? "waveform" : state == "Thinking" ? "cloud" : state == "Acting" ? "cursorarrow.click" : state == "Needs You" ? "exclamationmark.circle" : state == "Done" ? "checkmark" : "circle.fill")
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(Color(red: 0.79, green: 0.16, blue: 0.16)).offset(x: 15, y: -5).opacity(state == "Ready" ? 0 : 1)
                    }
                    Text(state).font(.system(size: 13, weight: .bold)).foregroundStyle(Color(red: 0.08, green: 0.08, blue: 0.08))
                }.frame(width: 100, height: 112).background(Color(red: 1, green: 0.992, blue: 0.973)).clipShape(RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(.black, lineWidth: 2))
            }
        }
        }.padding(30).background(Color(red: 0.969, green: 0.961, blue: 0.937))
    }
}
let path = CommandLine.arguments.dropFirst().first ?? "docs/hud-states.png"
try MainActor.assumeIsolated {
    _ = NSApplication.shared
    let renderer = ImageRenderer(content: Showcase())
    renderer.scale = 3
    guard let image = renderer.cgImage else { fatalError("Could not render HUD") }
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { fatalError("Could not create PNG") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Could not write PNG") }
    print("Generated \(path) (\(image.width)x\(image.height))")
}
