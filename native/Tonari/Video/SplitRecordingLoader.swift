import AVFoundation
import TonariCore

/// Feeds AVPlayer a split recording: the corrected head from memory, the
/// media straight from the network. AVPlayer takes no corrections to a file
/// it loads itself.
nonisolated final class SplitRecordingLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    /// A scheme AVFoundation can't load makes it ask the delegate.
    let asset = AVURLAsset(url: URL(string: "split-recording:///video.mp4")!)
    private let recording: SplitRecording
    private let url: URL
    private let headers: [String: String]
    /// Both delegates' calls, and with them the state below, stay on this queue.
    private let queue = DispatchQueue(label: "split-recording")
    private var session: URLSession!
    private var loads: [URLSessionTask: AVAssetResourceLoadingRequest] = [:]
    private var closed = false

    init(_ recording: SplitRecording, url: URL, headers: [String: String]) {
        self.recording = recording
        self.url = url
        self.headers = headers
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        let operations = OperationQueue()
        operations.underlyingQueue = queue
        session = URLSession(configuration: config, delegate: self, delegateQueue: operations)
        asset.resourceLoader.setDelegate(self, queue: queue)
    }

    /// The session holds on to its delegate until then. AVPlayer may still ask
    /// for data after, and a new task on an invalid session would crash.
    func close() {
        queue.async { [self] in
            closed = true
            session.invalidateAndCancel()
        }
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard !closed else { return false }
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = AVFileType.mp4.rawValue
            info.contentLength = recording.length
            info.isByteRangeAccessSupported = true
        }
        let request = loadingRequest.dataRequest!
        var start = request.requestedOffset
        let end = start + Int64(request.requestedLength)
        let headEnd = Int64(recording.head.count)
        if start < headEnd {
            let part = start..<min(end, headEnd)
            request.respond(with: recording.head.subdata(in: Int(part.lowerBound)..<Int(part.upperBound)))
            start = part.upperBound
        }
        guard start < end else {
            loadingRequest.finishLoading()
            return true
        }
        var range = URLRequest(url: url)
        for (name, value) in headers { range.setValue(value, forHTTPHeaderField: name) }
        range.setValue("bytes=\(start)-\(end - 1)", forHTTPHeaderField: "Range")
        let task = session.dataTask(with: range)
        loads[task] = loadingRequest
        task.resume()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        guard let task = loads.first(where: { $0.value === loadingRequest })?.key else { return }
        loads[task] = nil
        task.cancel()
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as! HTTPURLResponse).statusCode
        if status != 206 { DiagnosticLog.shared.write("video", "range_refused", ["status": status]) }
        completionHandler(status == 206 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        loads[dataTask]?.dataRequest!.respond(with: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        loads.removeValue(forKey: task)?.finishLoading(with: error)
    }
}
