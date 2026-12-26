/// One set of recognisers per trackpad, so frames from one never disturb another's finger.
public struct PadBank {
    private var pads: [Int: (slider: SliderEngine, tap: TapRecognizer, stroke: StrokeRecorder)] = [:]

    public init() {}

    public mutating func feed(device: Int, _ touches: [Touch], at time: Double, active: Bool,
                              widths: [Double], sliders: SliderConfig = .standard,
                              aspect: Double = 1) -> (steps: [Step], button: Int?, stroke: [Point]?) {
        var pad = pads[device] ?? (SliderEngine(), TapRecognizer(), StrokeRecorder())
        let steps = pad.slider.feed(touches, active: active, config: sliders)
        let button = pad.tap.feed(touches, at: time, active: active, widths: widths, row: sliders)
        let stroke = pad.stroke.feed(touches, active: active, sliders: sliders, aspect: aspect)
        pads[device] = pad
        return (steps, button, stroke)
    }

    public func owned(device: Int) -> Edge? { pads[device]?.slider.owned }

    public mutating func grab(device: Int, _ edge: Edge) -> Bool {
        pads[device]?.slider.grab(edge) ?? false
    }

    public func hasPendingTap(at time: Double) -> Bool {
        pads.values.contains { $0.tap.isPending(at: time) }
    }

    /// A physical click: fingers down are neither tapping nor drawing.
    public mutating func cancelTaps() {
        for device in pads.keys {
            pads[device]?.tap.cancel()
            pads[device]?.stroke.cancel()
            pads[device]?.slider.clicked()
        }
    }
}
