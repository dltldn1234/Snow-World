import SwiftUI

struct SnowballPlayground: View {
    @State private var positions: [CGPoint] = [
        CGPoint(x: 0.31, y: 0.84),
        CGPoint(x: 0.50, y: 0.85),
        CGPoint(x: 0.69, y: 0.84),
    ]
    @State private var placed: Set<Int> = []
    @State private var isSnowmanComplete = false
    @State private var toastVisible = false
    @State private var dragOrigins: [Int: CGPoint] = [:]

    private let target = CGPoint(x: 0.50, y: 0.77)
    private let targetRadius: CGFloat = 0.075
    private let ballSizes: [CGFloat] = [46, 58, 70]

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if !isSnowmanComplete {
                    targetMarker(in: geometry.size)

                    ForEach(0..<3, id: \.self) { index in
                        if !placed.contains(index) {
                            snowball(index: index, size: geometry.size)
                                .position(
                                    x: positions[index].x * geometry.size.width,
                                    y: positions[index].y * geometry.size.height
                                )
                                .gesture(dragBall(index: index, size: geometry.size))
                                .zIndex(Double(index + 1))
                        }
                    }
                } else {
                    snowman(in: geometry.size)
                        .transition(.scale.combined(with: .opacity))
                }

                if toastVisible {
                    Text(isSnowmanComplete ? "눈사람 완성! ☃️" : "눈덩이를 모아 눈사람을 만들어 보세요")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.38), in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 115)
                        .transition(.opacity)
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    withAnimation(.easeInOut(duration: 0.25)) { toastVisible = true }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func targetMarker(in size: CGSize) -> some View {
        VStack(spacing: 5) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 18))
            Text("여기에 눈덩이 모으기")
                .font(.system(size: 10, weight: .medium, design: .rounded))
        }
        .foregroundStyle(.white.opacity(0.68))
        .position(x: target.x * size.width, y: target.y * size.height - 57)
        .allowsHitTesting(false)
    }

    private func snowball(index: Int, size: CGSize) -> some View {
        let diameter = ballSizes[index]
        return ZStack {
            Circle()
                .fill(LinearGradient(colors: [.white, Color(red: 0.75, green: 0.88, blue: 0.96)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.23), radius: 8, y: 5)
            Circle()
                .fill(.white.opacity(0.5))
                .frame(width: diameter * 0.22, height: diameter * 0.13)
                .offset(x: -diameter * 0.2, y: -diameter * 0.22)
            Text("✦")
                .font(.system(size: 8 + CGFloat(index * 2)))
                .foregroundStyle(.white.opacity(0.75))
                .offset(x: diameter * 0.2, y: diameter * 0.08)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .accessibilityLabel("눈덩이 \(index + 1), 드래그해서 목표 지점에 놓으세요")
    }

    private func dragBall(index: Int, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if dragOrigins[index] == nil { dragOrigins[index] = positions[index] }
                let origin = dragOrigins[index] ?? positions[index]
                let next = CGPoint(
                    x: min(max(origin.x + value.translation.width / size.width, 0.04), 0.96),
                    y: min(max(origin.y + value.translation.height / size.height, 0.08), 0.96)
                )
                positions[index] = next
            }
            .onEnded { _ in
                dragOrigins[index] = nil
                let dx = positions[index].x - target.x
                let dy = positions[index].y - target.y
                if hypot(dx, dy) <= targetRadius {
                    positions[index] = CGPoint(x: target.x, y: target.y + CGFloat(index) * 0.006)
                    placed.insert(index)
                    if placed.count == 3 {
                        withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) {
                            isSnowmanComplete = true
                            toastVisible = true
                        }
                    }
                } else {
                    // A dropped ball rolls a little downhill under gravity.
                    let direction: CGFloat = positions[index].x < 0.5 ? -1 : 1
                    withAnimation(.easeOut(duration: 0.32)) {
                        positions[index].y = min(0.93, positions[index].y + 0.055)
                        positions[index].x = min(0.96, max(0.04, positions[index].x + direction * 0.012))
                    }
                }
            }
    }

    private func snowman(in size: CGSize) -> some View {
        VStack(spacing: 8) {
            VStack(spacing: -4) {
                snowmanBall(diameter: 48, face: true)
                snowmanBall(diameter: 67, face: false)
                snowmanBall(diameter: 88, face: false)
            }
            .overlay(alignment: .top) {
                HStack(spacing: 42) {
                    Capsule().fill(Color(red: 0.42, green: 0.66, blue: 0.89)).frame(width: 44, height: 7)
                        .rotationEffect(.degrees(-20)).offset(x: -24, y: 63)
                    Capsule().fill(Color(red: 0.42, green: 0.66, blue: 0.89)).frame(width: 44, height: 7)
                        .rotationEffect(.degrees(20)).offset(x: 24, y: 63)
                }
            }
            .overlay(alignment: .top) {
                Text("🎩").font(.system(size: 25)).offset(y: -20)
            }

            Button("다시 눈덩이 굴리기") {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                    isSnowmanComplete = false
                    placed.removeAll()
                    positions = [CGPoint(x: 0.31, y: 0.84), CGPoint(x: 0.50, y: 0.85), CGPoint(x: 0.69, y: 0.84)]
                }
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(.black.opacity(0.38), in: Capsule())
        }
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
        .position(x: target.x * size.width, y: target.y * size.height - 5)
        .accessibilityLabel("눈덩이 세 개로 완성한 눈사람")
    }

    private func snowmanBall(diameter: CGFloat, face: Bool) -> some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [.white, Color(red: 0.77, green: 0.89, blue: 0.96)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(.white.opacity(0.78), lineWidth: 1))
            if face {
                VStack(spacing: 4) {
                    HStack(spacing: 11) {
                        Circle().fill(.black).frame(width: 4, height: 4)
                        Circle().fill(.black).frame(width: 4, height: 4)
                    }
                    Capsule().fill(Color.orange).frame(width: 17, height: 4).rotationEffect(.degrees(-10))
                }
                .offset(y: 3)
            } else {
                VStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(Color(red: 0.24, green: 0.36, blue: 0.48)).frame(width: 5, height: 5) }
                }
                .offset(y: -diameter * 0.18)
            }
        }
        .frame(width: diameter, height: diameter)
    }
}
