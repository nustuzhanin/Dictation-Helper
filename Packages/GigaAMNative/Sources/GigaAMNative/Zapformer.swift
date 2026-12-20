import MLX

extension GigaAMModel {
    func features(_ samples: [Float]) -> MLXArray {
        let frames = (samples.count - 320) / 160 + 1
        let input = MLXArray(samples)
        let framed = asStrided(input, [1, frames, 320], strides: [samples.count, 160, 1])
        let windowed = framed * w("preprocessor.featurizer.0.spectrogram.window")
        let spectrum = MLXFFT.rfft(windowed, n: 320, axis: -1)
        let real = spectrum.realPart()
        let imaginary = spectrum.imaginaryPart()
        let power = real * real + imaginary * imaginary
        return log(clip(matmul(power, w("preprocessor.featurizer.0.mel_scale.fb")), min: 1e-9, max: 1e9))
            .transposed(0, 2, 1)
    }

    func encode(_ features: MLXArray?, state: EncoderState, final: Bool) -> MLXArray? {
        if let features {
            state.pending = state.pending.map { concatenated([$0, features], axis: 2) } ?? features
        }
        guard let pending = state.pending else { return nil }
        let total = pending.dim(2)
        let usable = final ? total : total / 32 * 32
        guard usable > 0 else { return nil }
        state.pending = pending[0..., 0..., usable...]

        // Process 32-frame chunks. A single large batch would break the streaming
        // attention/convolution cache windows, grow the attention matrix
        // quadratically and overflow the 10,000-entry RoPE table on long audio.
        var outputs: [MLXArray] = []
        var offset = 0
        while offset < usable {
            let count = min(32, usable - offset)
            var x = pending[0..., 0..., offset..<(offset + count)].asType(.float16)
            let padding = (32 - count % 32) % 32
            if padding > 0 {
                x = concatenated([x, MLXArray.zeros([1, 64, padding], dtype: .float16)], axis: 2)
            }
            var length = count
            x = frontend(x.transposed(0, 2, 1), length: &length, state: state)
            x = forwardChunk(x, length: length, state: state)
            state.position += length
            let output = x[0..., ..<length, 0...]
            eval(output)
            outputs.append(output)
            offset += count
        }

        state.materialize()
        return outputs.count == 1 ? outputs[0] : concatenated(outputs, axis: 1)
    }

    func frontend(_ input: MLXArray, length: inout Int, state: EncoderState) -> MLXArray {
        var x = input.expandedDimensions(axis: -1)
        var caches: [MLXArray] = []
        let prefix = "encoder.encoder_embed"
        for index in 0..<3 {
            let context = index == 0 ? 2 : 1
            let past = state.frontend.isEmpty
                ? MLXArray.zeros([1, context, x.dim(2), x.dim(3)], dtype: x.dtype)
                : state.frontend[index]
            var joined = concatenated([past, x], axis: 1)
            caches.append(joined[0..., length..<(length + context), 0..., 0...])
            if index == 0 {
                joined = padded(joined, widths: [.init(0), .init(0), .init(1), .init(0)])
            }
            x = silu(convolution2D(joined, prefix + ".conv\(index + 1)", stride: index == 0 ? 1 : 2))
            if index > 0 { length = (length + 1) / 2 }
            let valid = (MLXArray(0..<x.dim(1)) .< length).asType(x.dtype).reshaped(1, -1, 1, 1)
            x = x * valid
        }
        let past = state.frontend.isEmpty
            ? MLXArray.zeros([1, 2, x.dim(2), x.dim(3)], dtype: x.dtype)
            : state.frontend[3]
        let joined = concatenated([past, x], axis: 1)
        caches.append(joined[0..., length..<(length + 2), 0..., 0...])
        let cn = prefix + ".convnext"
        let paddedInput = padded(joined, widths: [.init(0), .init(0), .init(1), .init(0)])
        var y = convolution2D(paddedInput, cn + ".depthwise_conv", groups: 64)
        y = silu(convolution2D(y, cn + ".pointwise_conv1"))
        x = x + convolution2D(y, cn + ".pointwise_conv2")
        state.frontend = caches
        let flat = x.transposed(0, 1, 3, 2).reshaped(1, x.dim(1), -1)
        let valid = (MLXArray(0..<x.dim(1)) .< length).asType(x.dtype).reshaped(1, -1, 1)
        return linear(flat, prefix + ".out") * valid
    }

    private func forwardChunk(_ input: MLXArray, length: Int, state: EncoderState) -> MLXArray {
        var x = input
        var layerIndex = 0
        for stack in 0..<3 {
            let ds = stack == 1 ? 2 : 1
            let prefix = "encoder.encoder.encoders.\(stack)"
            if ds > 1 {
                let valid = (MLXArray(0..<x.dim(1)) .< length).asType(x.dtype).reshaped(1, -1, 1)
                x = x * valid
            }
            x = x.reshaped(1, -1, x.dim(2) * ds)
            let residual = x
            let projection = w(prefix + ".proj.weight") * (Float(1 / Double(x.dim(2)).squareRoot()) / 0.3)
            x = matmul(x, projection.T)
            let scales = w(prefix + ".residual_scales")
            var bypass = scales[0] * x
            x = w(prefix + ".input_scale") * x
            let valid = MLXArray(stride(from: 0, to: input.dim(1), by: ds).map { $0 < length }).reshaped(1, -1)
            for index in 0..<[4, 11, 4][stack] {
                x = streamLayer(x, prefix: prefix + ".layers.\(index)", heads: [12, 16, 12][stack],
                                ds: ds, valid: valid, position: state.position,
                                cache: &state.layers[layerIndex], convolution: stack != 1)
                bypass = bypass + scales[index + 1] * x
                layerIndex += 1
            }
            x = residual + matmul(bypass, projection)
            x = x.reshaped(1, -1, x.dim(2) / ds)
        }
        let f32 = x.asType(.float32)
        let eps = w("encoder.encoder.out_norm.eps").asType(.float32)
        let scale = w("encoder.encoder.out_norm.scale").asType(.float32)
        return (f32 * (scale * rsqrt(mean(f32 * f32, axis: -1, keepDims: true) + eps * eps))).asType(x.dtype)
    }

    private func streamLayer(
        _ input: MLXArray, prefix: String, heads: Int, ds: Int, valid: MLXArray,
        position: Int, cache: inout EncoderState.Layer, convolution: Bool
    ) -> MLXArray {
        var x = input + feedForward(input, prefix + ".feed_forward1")
        let queries = cache.query.map { concatenated([$0, input], axis: 1) } ?? input
        let values = cache.value.map { concatenated([$0, x], axis: 1) } ?? x
        let past = queries.dim(1) - x.dim(1)
        let queryPositions = MLXArray(stride(from: position, to: position + x.dim(1) * ds, by: ds)).reshaped(-1, 1)
        let keyPositions = MLXArray(stride(from: position - past * ds,
                                          to: position + x.dim(1) * ds, by: ds)).reshaped(1, -1)
        // MLX '/' is true division, even for integer arrays. Chunk IDs require
        // floor division so all eight frames can attend to each other.
        let sameChunk = floorDivide(queryPositions, 8) .== floorDivide(keyPositions, 8)
        let leftContext = (keyPositions .>= (queryPositions - 32)) .&& (keyPositions .<= queryPositions)
        let keyValid = concatenated([MLXArray.ones([1, past], dtype: .bool), valid], axis: 1)
        let context = (sameChunk .|| leftContext).expandedDimensions(axis: 0) .&& keyValid.expandedDimensions(axis: 1)
        x = x + attention(queries, values, prefix + ".self_attn", heads: heads, past: past, context: context)
        let keep = min(32 / ds, queries.dim(1))
        cache.query = queries[0..., (queries.dim(1) - keep)..., 0...]
        cache.value = values[0..., (values.dim(1) - keep)..., 0...]
        if convolution {
            x = x + streamConvolution(x, prefix: prefix + ".conv_module", valid: valid, context: context,
                                      cache: &cache, keep: 32 / ds, chunk: 8 / ds, position: position / ds)
            x = x + feedForward(x, prefix + ".feed_forward2")
        }
        return norm(input + 0.25 * (x - input), prefix + ".norm")
    }

    private func feedForward(_ x: MLXArray, _ prefix: String) -> MLXArray {
        linear(silu(linear(x, prefix + ".in_proj")), prefix + ".out_proj")
    }

    private func attention(_ queryInput: MLXArray, _ valueInput: MLXArray, _ prefix: String,
                           heads: Int, past: Int, context: MLXArray) -> MLXArray {
        let time = queryInput.dim(1)
        let qk = linear(norm(queryInput, prefix + ".in_norm"), prefix + ".qk_in_proj").split(parts: 2, axis: -1)
        let q = rope(qk[0].reshaped(1, time, heads, 32).transposed(0, 2, 1, 3))
        let k = rope(qk[1].reshaped(1, time, heads, 32).transposed(0, 2, 1, 3))
        let vg = linear(valueInput, prefix + ".vg_in_proj").split(parts: 3, axis: -1)
        let v = (vg[0] * sigmoid(vg[1])).reshaped(1, time, heads, 32).transposed(0, 2, 1, 3)
        // Padded queries may have no allowed keys. Match upstream's zero query /
        // all-keys-visible rule instead of feeding an all-masked row to SDPA.
        let empty = logicalNot(any(context, axis: -1, keepDims: true)).expandedDimensions(axis: 1)
        let queries = MLX.where(empty, MLXArray.zeros([1, heads, time - past, 32], dtype: q.dtype), q[0..., 0..., past..., 0...])
        let mask = context.expandedDimensions(axis: 1) .|| empty
        let output = MLXFast.scaledDotProductAttention(queries: queries, keys: k, values: v,
                                                       scale: 1 / Float(32).squareRoot(), mask: mask)
        let flat = output.transposed(0, 2, 1, 3).reshaped(1, time - past, heads * 32)
        return linear(flat * sigmoid(vg[2][0..., past..., 0...]), prefix + ".out_proj")
    }

    private func rope(_ x: MLXArray) -> MLXArray {
        let prefix = "encoder.encoder.rope_bank.tables.ed32_S10000_b10000"
        let cosines = w(prefix + ".cos")[0..., 0..., ..<x.dim(2), 0...]
        let sines = w(prefix + ".sin")[0..., 0..., ..<x.dim(2), 0...]
        let pairs = x.reshaped(1, x.dim(1), x.dim(2), 16, 2)
        let even = pairs[0..., 0..., 0..., 0..., 0]
        let odd = pairs[0..., 0..., 0..., 0..., 1]
        return stacked([even * cosines - odd * sines, even * sines + odd * cosines], axis: -1).reshaped(x.shape)
    }

    private func streamConvolution(
        _ input: MLXArray, prefix: String, valid: MLXArray, context: MLXArray,
        cache: inout EncoderState.Layer, keep: Int, chunk: Int, position: Int
    ) -> MLXArray {
        let parts = linear(input, prefix + ".in_proj").split(parts: 2, axis: -1)
        let x = parts[0] * valid.expandedDimensions(axis: -1).asType(input.dtype)
        let history = cache.mean.map { concatenated([$0, x], axis: 1) } ?? x
        let ctx = context.asType(.float32)
        let average = matmul(ctx, history.asType(.float32)) / maximum(sum(ctx, axis: -1, keepDims: true), 1)
        let weightedMean = average.asType(x.dtype) * w(prefix + ".weighted_mean.weights")
        cache.mean = history[0..., max(0, history.dim(1) - keep)..., 0...]
        let past = cache.convolution ?? MLXArray.zeros([1, 2, x.dim(2)], dtype: x.dtype)
        let joined = concatenated([past, x], axis: 1)
        cache.convolution = joined[0..., (joined.dim(1) - 2)..., 0...]
        let weight = w(prefix + ".depthwise_conv.weight")
        var y = conv1d(joined, weight[0..., ..<3, 0...], groups: x.dim(2)) + w(prefix + ".depthwise_conv.bias")
        let paddedInput = concatenated([x, MLXArray.zeros(past.shape, dtype: x.dtype)], axis: 1)
        let phase = (MLXArray(0..<x.dim(1)) + position) % chunk
        for tap in 1...2 {
            let visible = (phase + tap .< chunk).asType(x.dtype).reshaped(1, -1, 1)
            let tapWeight = weight[0..., 2 + tap, 0].reshaped(1, 1, -1)
            y = y + paddedInput[0..., tap..<(tap + x.dim(1)), 0...] * tapWeight * visible
        }
        return linear(silu((y + weightedMean) * sigmoid(parts[1])), prefix + ".out_proj")
    }
}
