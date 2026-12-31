import Foundation

/// 偵測主執行緒卡住（找問題用）：開著的時候每 100 ms 從背景排一個小工作到主執行緒，
/// 晚了超過 150 ms 才輪到，就把大約卡了多久寫進記錄檔。只在口述期間開著，平常不會多耗電。
final class MainThreadWatchdog {
    private static let interval: TimeInterval = 0.1
    private static let threshold: TimeInterval = 0.15

    private let queue = DispatchQueue(label: "Voicecribe.MainThreadWatchdog", qos: .utility)
    /// 以下只在 queue 上讀寫。
    private var timer: DispatchSourceTimer?
    /// 上一個排到主執行緒的工作還沒輪到。
    private var waiting = false

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .milliseconds(20))
            source.setEventHandler { [weak self] in self?.ping() }
            timer = source
            source.resume()
        }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
        }
    }

    /// 在 queue 上執行。
    private func ping() {
        // 上一個還沒輪到代表主執行緒正卡著：等它輪到時會一起算出卡了多久
        guard !waiting else { return }
        waiting = true
        let sent = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { [weak self] in
            let late = ProcessInfo.processInfo.systemUptime - sent
            if late > Self.threshold {
                AppLog.info(String(format: "主執行緒卡住約 %.0f ms", late * 1000))
            }
            self?.queue.async { self?.waiting = false }
        }
    }
}
