/// Steps waiting to be performed, netted per edge so a slow action never builds a backlog.
public struct StepQueue {
    private var pending: [Edge: Int] = [:]
    private var scheduled = false

    public init() {}

    /// True when the caller has to schedule a drain.
    public mutating func add(_ steps: [Step]) -> Bool {
        for step in steps { pending[step.edge, default: 0] += step.direction }
        if steps.isEmpty || scheduled { return false }
        scheduled = true
        return true
    }

    /// Net steps per edge since the last drain; edges that cancelled out are left out.
    public mutating func drain() -> [Edge: Int] {
        defer { (pending, scheduled) = ([:], false) }
        return pending.filter { $0.value != 0 }
    }
}
