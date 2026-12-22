import Foundation
import Metal

/// How much memory a model may use, and the context size that fits in it.
struct MemoryBudget: Sendable {
    var physicalBytes: Int64
    /// What the GPU can hold at once without slowing everything down.
    var gpuBytes: Int64

    static let current: MemoryBudget = {
        let physical = Int64(clamping: ProcessInfo.processInfo.physicalMemory)
        let gpu = MTLCreateSystemDefaultDevice().map { Int64(clamping: $0.recommendedMaxWorkingSetSize) } ?? physical * 2 / 3
        return .init(physicalBytes: physical, gpuBytes: gpu)
    }()

    /// The app sends up to about 20,000 characters of context plus the conversation, and allows 2,048 tokens of reply.
    /// 32K leaves room for long conversations; 8K is the least that works.
    static let contextRange = 8192...32768

    /// `weightBytes` excludes what stays on disk; see `GGUF.lazyBytes`.
    func contextSize(for model: GGUF, weightBytes: Int64, projectorBytes: Int64) -> Int {
        let compute: Int64 = 1 << 30
        let cache = Self.cacheCost(of: model)
        let available = gpuBytes - weightBytes - projectorBytes * 3 / 2 - compute - cache.fixed
        let fitting = cache.perToken > 0 ? Int(max(0, available) / cache.perToken) : Self.contextRange.upperBound
        let size = min(max(fitting / 1024 * 1024, Self.contextRange.lowerBound), Self.contextRange.upperBound)
        guard let trained = model.hyperparameter("context_length"), trained >= 512, trained < Double(size) else { return size }
        return Int(trained)
    }

    /// Bytes of attention cache at 16-bit precision. Layers with a sliding window or a recurrent state do not grow with the context.
    static func cacheCost(of model: GGUF) -> (perToken: Int64, fixed: Int64) {
        guard let layers = model.hyperparameter("block_count"), (1...1000).contains(layers),
              let heads = model.hyperparameter("attention.head_count", layer: 0), heads > 0,
              let width = model.hyperparameter("embedding_length") else { return (0, 0) }
        let key = model.hyperparameter("attention.key_length") ?? width / heads
        let value = model.hyperparameter("attention.value_length") ?? width / heads
        let window = model.hyperparameter("attention.sliding_window") ?? 0
        let interval = Int(min(max(model.hyperparameter("full_attention_interval") ?? 1, 1), 1000))

        var perToken = 0.0, fixed = 0.0
        for layer in 0..<Int(layers) {
            let groups = model.hyperparameter("attention.head_count_kv", layer: layer) ?? heads
            if window > 0, model.hyperparameter("attention.sliding_window_pattern", layer: layer) == 1 {
                let narrow = (model.hyperparameter("attention.key_length_swa") ?? key) + (model.hyperparameter("attention.value_length_swa") ?? value)
                fixed += 2 * narrow * groups * (window * 2 + 512)
            } else if (layer + 1) % interval == 0 {
                perToken += 2 * (key + value) * groups
            }
        }
        // The header is untrusted: keep absurd values from overflowing.
        func bytes(_ value: Double) -> Int64 { Int64(min(max(value, 0), 1e15)) }
        return (bytes(perToken), bytes(fixed))
    }
}
