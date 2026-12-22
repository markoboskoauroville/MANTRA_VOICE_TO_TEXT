import AVFoundation
import Accelerate

// HIS VOICE IN ELEVEN BANDS: the microphone's samples (an audio data output beside the file output, Recorder), 2048 at a
// time through an FFT, the power summed in eleven bands spaced evenly in octaves from 80 Hz to 11 kHz, in dB where a
// full-scale sine is 0. Also feeds the cut at pauses (Chunker) and the ellipse at the bottom (RecordingIndicator).
// Until v99 in Pill.swift, the floating bar, removed in v100.
final class MicBands: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let N = 2048, LOG2N = vDSP_Length(11)
    static let edges: [Double] = (0...11).map { 80 * pow(11000.0 / 80, Double($0) / 11) }
    let queue = DispatchQueue(label: "mic-bands")
    private let setup = vDSP_create_fftsetup(LOG2N, FFTRadix(kFFTRadix2))!
    private var window = [Float](repeating: 0, count: N)
    private var ring = [Float](repeating: 0, count: N)
    private var filled = 0
    private let lock = NSLock()
    private var latest: [Double]?

    override init() {
        super.init()
        vDSP_hann_window(&window, vDSP_Length(MicBands.N), Int32(vDSP_HANN_DENORM))
    }

    var db: [Double]? { lock.lock(); defer { lock.unlock() }; return latest }
    func reset() { lock.lock(); latest = nil; lock.unlock(); queue.async { self.filled = 0 } }

    func captureOutput(_ o: AVCaptureOutput, didOutput sb: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let fd = CMSampleBufferGetFormatDescription(sb), let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee,
              asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0, asbd.mBitsPerChannel == 32 else { return }
        var list = AudioBufferList(), block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sb, bufferListSizeNeededOut: nil, bufferListOut: &list,
              bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
              flags: 0, blockBufferOut: &block) == noErr, let data = list.mBuffers.mData else { return }
        let ch = Int(max(asbd.mChannelsPerFrame, 1)), interleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let n = Int(list.mBuffers.mDataByteSize) / 4 / (interleaved ? ch : 1)
        let p = data.assumingMemoryBound(to: Float.self)
        for i in 0..<n { ring.append(p[interleaved ? i * ch : i]) }
        Chunker.shared.feed(p, count: n, stride: interleaved ? ch : 1, rate: asbd.mSampleRate)      // v86: cut at pauses
        if ring.count > MicBands.N { ring.removeFirst(ring.count - MicBands.N) }      // once a buffer, not once a sample
        filled = min(filled + n, MicBands.N)
        latestFrom(rate: asbd.mSampleRate)
        RecordingIndicator.feed(ring, rate: asbd.mSampleRate)      // v62: the bottom ellipse's spectrum
    }

    // the bands of the last 2048 samples (also used by --bands on a file)
    func latestFrom(rate: Double) {
        guard filled >= MicBands.N / 2 else { return }
        let r = MicBands.analyse(ring, window: window, setup: setup, rate: rate)
        lock.lock(); latest = r; lock.unlock()
    }

    static func analyse(_ samples: [Float], window: [Float], setup: FFTSetup, rate: Double) -> [Double] {
        let N = MicBands.N
        var x = [Float](repeating: 0, count: N)
        vDSP_vmul(samples, 1, window, 1, &x, 1, vDSP_Length(N))
        var re = [Float](repeating: 0, count: N / 2), im = [Float](repeating: 0, count: N / 2)
        var power = [Float](repeating: 0, count: N / 2)
        re.withUnsafeMutableBufferPointer { rp in im.withUnsafeMutableBufferPointer { ip in
            var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
            x.withUnsafeBufferPointer { xp in
                xp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: N / 2) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(N / 2)) }
            }
            vDSP_fft_zrip(setup, &split, 1, MicBands.LOG2N, FFTDirection(FFT_FORWARD))
            vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(N / 2))
        } }
        // zrip is twice the usual transform; the Hann window (normalised to a peak of 1) passes half the amplitude
        // and spreads a sine's power over 1.5 bins' worth: a full-scale sine sums to (N/2)^2 * 1.5 here, i.e. 0 dB
        let full = Double(N / 2) * Double(N / 2) * 1.5
        let hz = rate / Double(N)
        return (0..<11).map { b in
            let lo = max(1, Int(ceil(edges[b] / hz))), hi = min(N / 2 - 1, Int(floor(edges[b + 1] / hz)))
            var sum = 0.0
            if lo <= hi { for k in lo...hi { sum += Double(power[k]) } }
            return sum > 0 ? 10 * log10(sum / full) : -140
        }
    }

    // --bands <audio>: the bands of a recording, a line every 0.1 s, to see the meter's numbers without a microphone
    static func printBands(_ url: URL) {
        guard let f = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: f.fileFormat.sampleRate, channels: 1)!,
                                         frameCapacity: AVAudioFrameCount(f.length)) else { print("cannot read"); return }
        let conv = AVAudioConverter(from: f.processingFormat, to: buf.format)
        let src = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try? f.read(into: src)
        var err: NSError?
        var given = false
        conv?.convert(to: buf, error: &err) { _, st in if given { st.pointee = .noDataNow; return nil }; given = true; st.pointee = .haveData; return src }
        let m = MicBands(), rate = f.fileFormat.sampleRate, step = Int(rate / 10)
        let s = UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength))
        var i = 0
        while i + N <= s.count {
            let r = analyse(Array(s[i..<(i + N)]), window: m.window, setup: m.setup, rate: rate)
            print(String(format: "%5.1f s ", Double(i) / rate) + r.map { String(format: "%5.0f", $0) }.joined())
            i += step
        }
    }
}
