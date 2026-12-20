import Foundation
import MLX

/// One mono, 16 kHz Float32 recording. All calls belong to the same serial queue.
public final class GigaAMStream {
    private let model: GigaAMModel
    private var encoder = EncoderState()
    private var wave: [Float] = []
    private var tokens: [Int] = []
    private var published = ""
    private var hidden: MLXArray?
    private var cell: MLXArray?
    private var prediction: MLXArray?
    private var predictionHidden: MLXArray?
    private var predictionCell: MLXArray?
    private var previous: Int?
    private var closed = false

    init(model: GigaAMModel) { self.model = model }

    public func append(_ samples: [Float]) throws -> String {
        guard !closed else { throw GigaAMError.streamClosed }
        guard samples.allSatisfy(\.isFinite) else {
            throw GigaAMError.invalidModel("non-finite audio samples")
        }
        wave.append(contentsOf: samples)
        return try process(final: false)
    }

    public func finish() throws -> String {
        guard !closed else { return "" }
        defer { cancel() }
        return try process(final: true)
    }

    public func cancel() {
        closed = true
        wave = []
        tokens = []
        encoder = EncoderState()
        hidden = nil
        cell = nil
        prediction = nil
        predictionHidden = nil
        predictionCell = nil
    }

    /// Clears the text buffer while keeping the encoder and RNN-T state. Used
    /// when a segment is flushed without stopping the continuous stream.
    public func resetText() {
        published = ""
        tokens = []
    }

    private func process(final: Bool) throws -> String {
        let frames = wave.count < 320 ? 0 : (wave.count - 320) / 160 + 1
        var features: MLXArray?
        if frames > 0 {
            let count = (frames - 1) * 160 + 320
            features = model.features(Array(wave.prefix(count)))
            wave.removeFirst(frames * 160)
        }
        if let encoded = model.encode(features, state: encoder, final: final) {
            // Tiny sequential RNN-T steps run faster on CPU unified memory than
            // launching a GPU kernel for every individual emitted symbol.
            //
            // Use the shared default CPU stream. `Stream.withNewDefaultStream`
            // allocates a brand-new MLX stream on every call, and MLX's
            // scheduler spawns a dedicated OS thread for each CPU stream and
            // never reaps it, even after `mlx_stream_free`. One call per audio
            // chunk therefore leaked a thread every ~320 ms of dictation until
            // thread creation failed and MLX trapped (SIGTRAP) after minutes of
            // continuous recording.
            Device.withDefaultDevice(.cpu) {
                decode(encoded.asType(.float32))
            }
        }
        let text = try model.tokenizer.decode(tokens, final: final)
        guard text.utf8.starts(with: published.utf8) else {
            throw GigaAMError.invalidModel("unstable streaming tokenizer output")
        }
        let delta = String(decoding: text.utf8.dropFirst(published.utf8.count), as: UTF8.self)
        published = text
        return delta
    }

    private func predict() {
        let prefix = "heads.e2e.decoder"
        let embedding = previous.map { model.w(prefix + ".embed.weight")[$0].reshaped(1, 320) }
            ?? MLXArray.zeros([1, 320])
        var gates = matmul(embedding, model.w(prefix + ".lstm.weight_ih_l0").T)
        gates = gates + model.w(prefix + ".lstm.bias_ih_l0") + model.w(prefix + ".lstm.bias_hh_l0")
        if let hidden { gates = gates + matmul(hidden, model.w(prefix + ".lstm.weight_hh_l0").T) }
        let parts = gates.split(parts: 4, axis: -1)
        let nextCell = sigmoid(parts[0]) * tanh(parts[2]) + sigmoid(parts[1]) * (cell ?? MLXArray.zeros([1, 320]))
        let nextHidden = sigmoid(parts[3]) * tanh(nextCell)
        prediction = nextHidden.reshaped(1, 1, 320)
        predictionHidden = nextHidden
        predictionCell = nextCell
        eval(nextHidden, nextCell)
    }

    private func decode(_ encoded: MLXArray) {
        let prefix = "heads.e2e.joint"
        let projected = model.linear(encoded, prefix + ".enc")
        eval(projected)
        var frame = 0
        var repeats = 0
        while frame < encoded.dim(1) {
            if prediction == nil { predict() }
            let end = min(frame + 8, encoded.dim(1))
            let combined = projected[0..., frame..<end, 0...] + model.linear(prediction!, prefix + ".pred")
            let logits = model.linear(maximum(combined, 0), prefix + ".joint_net.1")
            let labels = argMax(logits, axis: -1).asArray(Int32.self)
            guard let delta = labels.firstIndex(where: { $0 != 1024 }) else {
                frame = end
                repeats = 0
                continue
            }
            frame += delta
            repeats = delta == 0 ? repeats + 1 : 1
            let token = Int(labels[delta])
            tokens.append(token)
            previous = token
            hidden = predictionHidden
            cell = predictionCell
            prediction = nil
            predictionHidden = nil
            predictionCell = nil
            if repeats >= 10 {
                frame += 1
                repeats = 0
            }
        }
    }
}
