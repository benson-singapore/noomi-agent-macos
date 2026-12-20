import AVFoundation

/// Speech that arrives piece by piece over the server's WebSocket, as AAC.
struct SpeechStream {
    let chunks: AsyncThrowingStream<Data, Error>
    /// Ends once everything has been received, however that went.
    let task: Task<Void, Never>

    /// How long the first piece may take before giving up on this way of asking.
    private static let patience = Duration.seconds(8)

    func cancel() {
        task.cancel()
    }

    /// The server makes one recording at a time and drops a second socket, so each waits its turn.
    init(request: URLRequest, speaker: String, text: String, after previous: Task<Void, Never>? = nil) {
        let (chunks, feed) = AsyncThrowingStream.makeStream(of: Data.self)
        self.chunks = chunks
        task = Task {
            await previous?.value
            if Task.isCancelled {
                feed.finish(throwing: CancellationError())
                return
            }
            let socket = URLSession.shared.webSocketTask(with: request)
            // A cached sentence comes as one message holding all of it.
            socket.maximumMessageSize = 32 * 1024 * 1024
            socket.resume()
            var heard = false
            let watchdog = Task {
                try await Task.sleep(for: Self.patience)
                socket.cancel()
            }
            defer {
                watchdog.cancel()
                socket.cancel(with: .normalClosure, reason: nil)
            }
            struct Reply: Decodable {
                struct Payload: Decodable {
                    let audio: String?
                    let message: String?
                }
                let type: String
                let data: Payload?
            }
            do {
                try await withTaskCancellationHandler {
                    let body = try JSONSerialization.data(withJSONObject: [
                        "speaker": speaker, "text_content": text, "cache": true,
                    ])
                    try await socket.send(.string(String(decoding: body, as: UTF8.self)))
                    while true {
                        let message: Data = switch try await socket.receive() {
                        case .string(let string): Data(string.utf8)
                        case .data(let data): data
                        @unknown default: Data()
                        }
                        let reply = try JSONDecoder().decode(Reply.self, from: message)
                        if reply.type == "error" {
                            throw ServiceError(message: reply.data?.message ?? "语音合成失败")
                        }
                        if let audio = reply.data?.audio.flatMap({ Data(base64Encoded: $0) }), !audio.isEmpty {
                            heard = true
                            watchdog.cancel()
                            feed.yield(audio)
                        }
                        if reply.type == "complete" { break }
                    }
                } onCancel: {
                    socket.cancel()
                }
                if !heard { throw ServiceError(message: "语音服务没有返回音频") }
                feed.finish()
            } catch {
                feed.finish(throwing: error)
            }
        }
    }
}

/// Turns a stream of ADTS frames, cut anywhere, into samples that can be played.
struct ADTSDecoder {
    private var pending = Data()
    private var converter: AVAudioConverter?

    private static let rates: [Double] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
    private static let samplesPerPacket: AVAudioFrameCount = 1024

    /// The samples completed by this piece; nil while a frame is still half there.
    mutating func decode(_ chunk: Data) throws -> AVAudioPCMBuffer? {
        pending.append(chunk)
        let bytes = [UInt8](pending)
        var packets: [ArraySlice<UInt8>] = []
        var start = 0
        var rate = 0.0
        var channels: AVAudioChannelCount = 0
        while bytes.count - start >= 7 {
            guard bytes[start] == 0xFF, bytes[start + 1] & 0xF6 == 0xF0 else { throw Self.unreadable }
            let header = bytes[start + 1] & 1 == 1 ? 7 : 9
            let length = Int(bytes[start + 3] & 0x03) << 11 | Int(bytes[start + 4]) << 3 | Int(bytes[start + 5]) >> 5
            let index = Int(bytes[start + 2] >> 2 & 0x0F)
            guard length > header, index < Self.rates.count else { throw Self.unreadable }
            if bytes.count - start < length { break }
            rate = Self.rates[index]
            channels = AVAudioChannelCount((bytes[start + 2] & 1) << 2 | bytes[start + 3] >> 6)
            packets.append(bytes[start + header..<start + length])
            start += length
        }
        pending = Data(bytes[start...])
        guard !packets.isEmpty else { return nil }

        if converter == nil {
            var description = AudioStreamBasicDescription(
                mSampleRate: rate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
                mFramesPerPacket: Self.samplesPerPacket, mBytesPerFrame: 0, mChannelsPerFrame: channels,
                mBitsPerChannel: 0, mReserved: 0)
            guard let source = AVAudioFormat(streamDescription: &description),
                  let target = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)
            else { throw Self.unreadable }
            converter = AVAudioConverter(from: source, to: target)
        }
        guard let converter else { throw Self.unreadable }

        let input = AVAudioCompressedBuffer(format: converter.inputFormat, packetCapacity: AVAudioPacketCount(packets.count),
                                            maximumPacketSize: packets.map(\.count).max() ?? 0)
        guard let descriptions = input.packetDescriptions else { throw Self.unreadable }
        var offset = 0
        for (number, packet) in packets.enumerated() {
            packet.withUnsafeBytes { raw in
                input.data.advanced(by: offset).copyMemory(from: raw.baseAddress!, byteCount: raw.count)
            }
            descriptions[number] = AudioStreamPacketDescription(
                mStartOffset: Int64(offset), mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
            offset += packet.count
        }
        input.packetCount = AVAudioPacketCount(packets.count)
        input.byteLength = UInt32(offset)

        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat,
                                            frameCapacity: AVAudioFrameCount(packets.count) * Self.samplesPerPacket)
        else { throw Self.unreadable }
        var used = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if used {
                status.pointee = .noDataNow
                return nil
            }
            used = true
            status.pointee = .haveData
            return input
        }
        if let error { throw error }
        return output.frameLength > 0 ? output : nil
    }

    private static var unreadable: ServiceError { ServiceError(message: "语音服务返回的音频无法解码") }
}
