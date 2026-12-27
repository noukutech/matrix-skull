// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

/// The colours of one moment. Rain, skull and caption all use the same ones.
struct Palette: Equatable {
    var trail: SIMD3<Float>
    var lead: SIMD3<Float>
}

extension RainSettings {
    /// The main colour, visited by each of the others in turn.
    func palette(at time: Double) -> Palette {
        let main = colors.first ?? [1, 1, 1]
        var trail = main
        if colors.count > 1, colorPeriod > 0 {
            let visit = Int(time / colorPeriod)
            let start = colorPeriod * mainColorShare, now = time - Double(visit) * colorPeriod
            // Rises from 0 after `start` and is back at 0 when the period ends.
            let edge = min(now - start, colorPeriod - now) / max(0.001, colorFade)
            let amount = Float(min(1, max(0, edge)))
            trail += (colors[1 + visit % (colors.count - 1)] - main) * (amount * amount * (3 - 2 * amount))
            if amount == 1 { trail = colors[1 + visit % (colors.count - 1)] }
        }
        return Palette(trail: trail, lead: trail + (SIMD3(repeating: 1) - trail) * leadWhiteness)
    }
}

extension SkullSettings {
    /// Each carries the seconds since it began.
    enum Phase: Equatable {
        case rain, forming(Double), held(Double), dissolving(Double)
    }

    /// Seconds since the skull began to form.
    func elapsed(in phase: Phase) -> Double {
        switch phase {
        case .rain: 0
        case .forming(let now): now
        case .held(let now): forming + now
        case .dissolving(let now): forming + held + now
        }
    }

    /// What happens at a time since the start, and how many skulls came before.
    func phase(at time: Double) -> (phase: Phase, appearance: Int) {
        let count = Double(styles.count), cycle = forming + held + dissolving + gap
        let round = count * cycle - gap + roundBreak
        guard time >= firstAfter, count > 0, cycle > 0, round > 0 else { return (.rain, 0) }
        let rounds = ((time - firstAfter) / round).rounded(.down), inRound = time - firstAfter - rounds * round
        // The break after a round belongs to its last skull.
        let turn = min(count - 1, (inRound / cycle).rounded(.down))
        let appearance = Int(rounds * count + turn), now = inRound - turn * cycle
        if now < forming { return (.forming(now), appearance) }
        if now < forming + held { return (.held(now - forming), appearance) }
        if now < forming + held + dissolving { return (.dissolving(now - forming - held), appearance) }
        return (.rain, appearance)
    }
}
