// Native Swift port of the GigaAM v4 inference operations in vanch007/mlx-gigaam.
// Upstream and model weights: MIT, Copyright (c) 2026 Giga. See THIRD_PARTY_NOTICES.md.
import Foundation
import MLX

/// Immutable weights shared by recording streams. Call load/inference on a serial
/// background queue; MLXArray objects must not be accessed concurrently.
public final class GigaAMModel {
    let weights: [String: MLXArray]
    let quantizedWeights: [String: (wq: MLXArray, scales: MLXArray, biases: MLXArray?)]
    let tokenizer: SentencePiece

    public init(directory: URL) throws {
        let config = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("config.json")))
        guard let config = config as? [String: Any],
              let cfg = config["cfg"] as? [String: Any],
              let encoder = cfg["encoder"] as? [String: Any],
              encoder["_target_"] as? String == "gigaam.encoder.ZapformerEncoder",
              encoder["encoder_dim"] as? String == "768,1024,768",
              encoder["num_encoder_layers"] as? String == "4,11,4",
              encoder["activation"] as? String == "SiLU",
              let preprocessor = cfg["preprocessor"] as? [String: Any],
              preprocessor["sample_rate"] as? Int == 16_000,
              preprocessor["n_fft"] as? Int == 320,
              preprocessor["hop_length"] as? Int == 160,
              preprocessor["center"] as? Bool == false else {
            throw GigaAMError.invalidModel("unsupported architecture (expected GigaAM v4 RNN-T)")
        }
        tokenizer = try SentencePiece(data: Data(contentsOf: directory.appendingPathComponent("e2e_tokenizer.model")))
        guard tokenizer.pieces.count == 1_024 else {
            throw GigaAMError.invalidModel("expected a 1024-piece e2e vocabulary")
        }

        var raw = try loadArrays(url: directory.appendingPathComponent("model.safetensors"))
        var loaded: [String: MLXArray] = [:]
        var quantized: [String: (wq: MLXArray, scales: MLXArray, biases: MLXArray?)] = [:]
        for (key, shape) in Self.expectedShapes {
            guard let tensor = raw.removeValue(forKey: "model." + key) ?? raw.removeValue(forKey: key),
                  tensor.shape == shape else {
                throw GigaAMError.invalidModel("missing or incompatible tensor \(key)")
            }
            var value = tensor.asType(key.hasPrefix("encoder.") ? .float16 : .float32)
            if key.hasPrefix("encoder.encoder_embed."), key.hasSuffix(".weight"), value.ndim == 4 {
                value = value.transposed(0, 2, 3, 1)
            }
            if value.ndim == 3 && key.hasSuffix("depthwise_conv.weight") {
                value = value.transposed(0, 2, 1)
            }
            // Match the previous runtime: Q8 affine linear weights, fp16 encoder
            // norms/convolutions, and fp32 RNN-T head and feature extraction.
            if Self.isQuantizedLinear(key) {
                let packed = MLX.quantized(value, groupSize: 64, bits: 8)
                eval(packed.wq, packed.scales)
                if let biases = packed.biases { eval(biases) }
                quantized[key] = packed
            } else {
                eval(value)
                loaded[key] = value
            }
        }
        weights = loaded
        quantizedWeights = quantized
    }

    public func makeStream() -> GigaAMStream { GigaAMStream(model: self) }

    func w(_ key: String) -> MLXArray { weights[key]! }

    func linear(_ x: MLXArray, _ prefix: String) -> MLXArray {
        let key = prefix + ".weight"
        let y: MLXArray
        if let q = quantizedWeights[key] {
            y = quantizedMM(x, q.wq, scales: q.scales, biases: q.biases, groupSize: 64, bits: 8)
        } else {
            y = matmul(x, w(key).T)
        }
        if let bias = weights[prefix + ".bias"] { return y + bias }
        return y
    }

    func norm(_ x: MLXArray, _ prefix: String) -> MLXArray {
        MLXFast.rmsNorm(x, weight: w(prefix + ".weight"), eps: 1e-6)
    }

    func convolution2D(_ x: MLXArray, _ prefix: String, stride: Int = 1, groups: Int = 1) -> MLXArray {
        conv2d(x, w(prefix + ".weight"), stride: .init(stride), groups: groups) + w(prefix + ".bias")
    }

    private static func isQuantizedLinear(_ key: String) -> Bool {
        key.hasPrefix("encoder.") && key.hasSuffix(".weight") && (
            key.contains(".in_proj.") || key.contains(".out_proj.") ||
            key.contains(".qk_in_proj.") || key.contains(".vg_in_proj.") ||
            key == "encoder.encoder_embed.out.weight"
        )
    }

    /// Validate before entering MLX: malformed weights should be a recoverable
    /// preparation error, not a shape exception inside a Metal operation.
    private static var expectedShapes: [String: [Int]] {
        var result: [String: [Int]] = [:]
        func linear(_ prefix: String, _ input: Int, _ output: Int, bias: Bool = true) {
            result[prefix + ".weight"] = [output, input]
            if bias { result[prefix + ".bias"] = [output] }
        }
        func conv(_ prefix: String, _ input: Int, _ output: Int, _ kernel: Int, groups: Int = 1) {
            result[prefix + ".weight"] = [output, input / groups, kernel, kernel]
            result[prefix + ".bias"] = [output]
        }
        let front = "encoder.encoder_embed"
        conv(front + ".conv1", 1, 16, 3)
        conv(front + ".conv2", 16, 32, 3)
        conv(front + ".conv3", 32, 64, 3)
        conv(front + ".convnext.depthwise_conv", 64, 64, 3, groups: 64)
        conv(front + ".convnext.pointwise_conv1", 64, 192, 1)
        conv(front + ".convnext.pointwise_conv2", 192, 64, 1)
        linear(front + ".out", 960, 768)
        for stack in 0..<3 {
            let dim = [768, 1024, 768][stack]
            let count = [4, 11, 4][stack]
            let heads = [12, 16, 12][stack]
            let prefix = "encoder.encoder.encoders.\(stack)"
            linear(prefix + ".proj", stack == 1 ? 1536 : 768, dim, bias: false)
            result[prefix + ".residual_scales"] = [count + 1]
            result[prefix + ".input_scale"] = [1]
            for layer in 0..<count {
                let p = prefix + ".layers.\(layer)"
                for ff in stack == 1 ? [1] : [1, 2] {
                    linear(p + ".feed_forward\(ff).in_proj", dim, dim * 4)
                    linear(p + ".feed_forward\(ff).out_proj", dim * 4, dim)
                }
                result[p + ".norm.weight"] = [dim]
                result[p + ".self_attn.in_norm.weight"] = [dim]
                linear(p + ".self_attn.qk_in_proj", dim, 2 * heads * 32)
                linear(p + ".self_attn.vg_in_proj", dim, 3 * heads * 32)
                linear(p + ".self_attn.out_proj", heads * 32, dim)
                if stack != 1 {
                    linear(p + ".conv_module.in_proj", dim, 2 * dim)
                    linear(p + ".conv_module.out_proj", dim, dim)
                    result[p + ".conv_module.depthwise_conv.weight"] = [dim, 1, 5]
                    result[p + ".conv_module.depthwise_conv.bias"] = [dim]
                    result[p + ".conv_module.weighted_mean.weights"] = [dim]
                }
            }
        }
        let rope = "encoder.encoder.rope_bank.tables.ed32_S10000_b10000"
        result[rope + ".cos"] = [1, 1, 10000, 16]
        result[rope + ".sin"] = [1, 1, 10000, 16]
        result["encoder.encoder.out_norm.scale"] = []
        result["encoder.encoder.out_norm.eps"] = []
        let head = "heads.e2e"
        result[head + ".decoder.embed.weight"] = [1025, 320]
        result[head + ".decoder.lstm.weight_ih_l0"] = [1280, 320]
        result[head + ".decoder.lstm.weight_hh_l0"] = [1280, 320]
        result[head + ".decoder.lstm.bias_ih_l0"] = [1280]
        result[head + ".decoder.lstm.bias_hh_l0"] = [1280]
        linear(head + ".joint.enc", 768, 320)
        linear(head + ".joint.pred", 320, 320)
        linear(head + ".joint.joint_net.1", 320, 1025)
        result["preprocessor.featurizer.0.mel_scale.fb"] = [161, 64]
        result["preprocessor.featurizer.0.spectrogram.window"] = [320]
        return result
    }
}

// Match mlx.nn.silu's fused kernel. Separate fp16 sigmoid/multiply operations
// introduce extra rounding at every layer and can change the decoded words.
let silu: @Sendable (MLXArray) -> MLXArray = compile(shapeless: true) { x in x * sigmoid(x) }

/// Encoder state is bounded: 320 ms pending features, 32 frames of attention
/// history per layer, and the causal convolution tails.
final class EncoderState {
    struct Layer {
        var query: MLXArray?
        var value: MLXArray?
        var mean: MLXArray?
        var convolution: MLXArray?
    }

    var pending: MLXArray?
    var frontend: [MLXArray] = []
    var layers = Array(repeating: Layer(), count: 19)
    var position = 0

    func materialize() {
        var arrays = frontend
        if let pending { arrays.append(pending) }
        for layer in layers {
            arrays += [layer.query, layer.value, layer.mean, layer.convolution].compactMap { $0 }
        }
        eval(arrays)
    }
}
