import AVFoundation
import CoreAudio

/// Shared audio engine. Worlds attach their own source nodes to `worldBus`.
/// Sound is muted until the panel opens, then fades in over 300 ms.
/// (Reverb, limiter and per-world sends are expanded in Milestone 2.)
@MainActor
final class AudioEngine {
    static let shared = AudioEngine()
    let engine = AVAudioEngine()
    /// Everything worlds make flows through here.
    let worldBus = AVAudioMixerNode()
    private let master = AVAudioMixerNode()
    private var limiter: AVAudioUnitEffect?
    private var fadeTimer: Timer?
    private var micTimer: Timer?
    private var gain: Float = 0
    private var target: Float = 0
    private(set) var running = false

    private init() {
        engine.attach(worldBus)
        engine.attach(master)
        let desc = AudioComponentDescription(componentType: kAudioUnitType_Effect,
                                             componentSubType: kAudioUnitSubType_PeakLimiter,
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        let lim = AVAudioUnitEffect(audioComponentDescription: desc)
        engine.attach(lim)
        limiter = lim
        var fmt = engine.outputNode.inputFormat(forBus: 0)
        if fmt.sampleRate == 0 || fmt.channelCount == 0 { fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)! }
        let synth = Synth(sampleRate: fmt.sampleRate)
        Synth._shared = synth
        engine.attach(synth.sourceNode)
        engine.connect(synth.sourceNode, to: worldBus, format: AVAudioFormat(standardFormatWithSampleRate: fmt.sampleRate, channels: 2))
        engine.connect(worldBus, to: lim, format: fmt)
        engine.connect(lim, to: master, format: fmt)
        engine.connect(master, to: engine.mainMixerNode, format: fmt)
        master.outputVolume = 0
    }

    /// Effective output level: master * sound toggle * call ducking.
    private var desiredGain: Float {
        let s = Settings.shared
        guard s.soundOn else { return 0 }
        var g = Float(s.masterVolume)
        if s.quietOnCall && MicActivity.isMicInUse { g *= 0.25 }
        return g
    }

    func start() {
        if !running {
            engine.prepare()
            do { try engine.start(); running = true } catch { NSLog("PanelSense: audio engine failed to start: \(error)") }
        }
        Synth.shared.enabled = true
        fade(to: desiredGain, duration: 0.3)
        micTimer?.invalidate()
        micTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLevel() }
        }
        micTimer?.tolerance = 0.5
    }

    func refreshLevel() { if running { fade(to: desiredGain, duration: 0.15) } }

    func stop() {
        guard running else { return }
        Synth.shared.enabled = false
        micTimer?.invalidate(); micTimer = nil
        fade(to: 0, duration: 0.15) { [weak self] in
            guard let self, self.target == 0 else { return }
            self.engine.pause()
            self.running = false
        }
    }

    private func fade(to t: Float, duration: TimeInterval, done: (() -> Void)? = nil) {
        fadeTimer?.invalidate()
        target = t
        let start = gain
        let begin = CACurrentMediaTime()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 90, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let p = min(1, (CACurrentMediaTime() - begin) / max(duration, 0.001))
                let eased = Float(p * p * (3 - 2 * p))
                self.gain = start + (t - start) * eased
                self.master.outputVolume = self.gain
                if p >= 1 { timer.invalidate(); done?() }
            }
        }
    }
}

/// Detects whether any app is using the default input device (a call, a recording).
enum MicActivity {
    static var isMicInUse: Bool {
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr, dev != 0 else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }
}
