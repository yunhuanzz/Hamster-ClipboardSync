//
//  WebAudioCapture.swift
//  HamsterKeyboardKit
//
//  键盘扩展内麦克风采集: 隐藏 WKWebView + getUserMedia。
//
//  背景: iOS 键盘扩展进程里直接用 AVAudioEngine/AudioQueue 录音
//  不可靠 (易被宿主杀掉或权限报错), 行业旧做法是跳主 App 录音。
//  2026-11 Raycast 公开的新路线: WKWebView 的媒体采集跑在 WebKit
//  自己的 WebContent/GPU 进程里, 不受键盘进程限制; 键盘里放一个
//  1x1 的不可见 web view, 页面里 getUserMedia 拿到麦克风,
//  ScriptProcessor 把音频降采样到 16kHz/16bit/单声道 PCM,
//  base64 经 WKScriptMessageHandler 回传原生。公开复现仓库
//  stephancill/ios-keyboard-dictation (MIT) 验证了这条路;
//  本文件是按同一架构自写的实现, 未复制其代码。
//
//  要点 (缺一不可, 都是实测踩出来的约束):
//  - web view 必须在键盘的 view 层级里 (1x1, alpha 0.01),
//    不能 hidden/离屏, 否则 WebKit 判定 inactive 并节流。
//  - getUserMedia 只在 secure context 存在: 内联 HTML 用 https
//    base URL 加载 (该域名从不真正请求)。
//  - WKUIDelegate 的 requestMediaCapturePermissionFor 直接 grant,
//    跳过 WebKit 的按源弹窗; App 本身的麦克风权限仍由系统管,
//    需用户先在主 App 里授权。
//  - AudioContext 只在开始采集时创建, 键盘 merely 可见时不碰
//    音频焦点/蓝牙路由。
//  - 死人开关: 原生每秒发心跳, 页面 3 秒收不到就自己停麦克风,
//    防键盘被收起/扩展被挂起后还在录。pagehide/轨道结束/
//    音频会话中断也停。
//

import OSLog
import UIKit
import WebKit

/// 采集回调。全部在主线程调用。
struct WebAudioCaptureCallbacks {
  /// 页面加载完成, 可以 start。
  var onReady: () -> Void
  /// 麦克风已打开, 音频开始流入。
  var onStarted: () -> Void
  /// 一块 16kHz/16bit/单声道 PCM + 该块 RMS (0~1, 波形动画用)。
  var onAudio: (Data, Float) -> Void
  /// 采集结束 (主动 stop 之外的原因: 失败/中断/心跳超时)。
  /// 参数是给用户看的中文原因。
  var onEnded: (String) -> Void
}

final class WebAudioCapture: NSObject {
  static let sampleRate: Double = 16_000

  var callbacks: WebAudioCaptureCallbacks?

  private(set) var isReady = false
  private(set) var isCapturing = false

  private let webView: WKWebView
  private var heartbeatTimer: Timer?
  /// 主动 stop 时置 true, 页面回的 interrupted 不再当错误报。
  private var stoppingIntentionally = false

  override init() {
    let configuration = WKWebViewConfiguration()
    configuration.allowsInlineMediaPlayback = true
    configuration.mediaTypesRequiringUserActionForPlayback = []
    // 不落任何网站数据: 页面是内联的, 也没有 cookie/storage 需求。
    configuration.websiteDataStore = .nonPersistent()
    webView = WKWebView(
      frame: CGRect(x: 0, y: 0, width: 1, height: 1),
      configuration: configuration)
    super.init()
    configuration.userContentController.add(
      WeakScriptMessageHandler(target: self), name: "qiziCapture")
    webView.uiDelegate = self
    webView.navigationDelegate = self
    webView.alpha = 0.01
    webView.isUserInteractionEnabled = false
    webView.accessibilityElementsHidden = true
  }

  /// 把 web view 挂进键盘层级并加载采集页面。键盘每次弹出时调用,
  /// 重复调用无副作用 (已在层级里就只确保在最底层)。
  func attach(to view: UIView) {
    if webView.superview !== view {
      webView.removeFromSuperview()
      view.addSubview(webView)
      webView.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
      isReady = false
      loadPage()
    }
    view.sendSubviewToBack(webView)
  }

  /// 开始采集。页面未就绪时返回 false, 调用方给用户提示,
  /// 不假装开始了。
  @discardableResult
  func start() -> Bool {
    guard isReady, !isCapturing else { return false }
    isCapturing = true
    stoppingIntentionally = false
    heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      self?.webView.evaluateJavaScript("qiziCaptureHeartbeat()")
    }
    webView.evaluateJavaScript("qiziStartCapture(); 0") { [weak self] _, error in
      guard let error else { return }
      self?.finish(reason: "语音采集启动失败：\(error.localizedDescription)")
    }
    return true
  }

  /// 主动停止 (松手/取消)。不触发 onEnded。
  func stop() {
    guard isCapturing else { return }
    stoppingIntentionally = true
    webView.evaluateJavaScript("qiziStopCapture(); 0")
    isCapturing = false
    heartbeatTimer?.invalidate()
    heartbeatTimer = nil
  }

  /// 键盘收起时调用: 停采集但保留页面 (下次弹出免重载)。
  func suspend() {
    stop()
  }

  private func loadPage() {
    webView.loadHTMLString(
      Self.page,
      baseURL: URL(string: "https://voice.qizi.invalid/"))
  }

  private func finish(reason: String) {
    heartbeatTimer?.invalidate()
    heartbeatTimer = nil
    guard isCapturing else { return }
    isCapturing = false
    if !stoppingIntentionally {
      callbacks?.onEnded(reason)
    }
  }

  fileprivate func handleMessage(_ body: Any) {
    guard let message = body as? [String: Any],
          let type = message["type"] as? String
    else { return }
    switch type {
    case "ready":
      isReady = true
      callbacks?.onReady()
    case "started":
      if isCapturing {
        callbacks?.onStarted()
      }
    case "audio":
      guard isCapturing,
            let base64 = message["data"] as? String,
            let data = Data(base64Encoded: base64)
      else { return }
      let rms = (message["rms"] as? NSNumber)?.floatValue ?? 0
      callbacks?.onAudio(data, rms)
    case "failed":
      let detail = message["reason"] as? String ?? "未知错误"
      finish(reason: Self.userFacingFailure(detail))
    case "interrupted":
      finish(reason: "语音采集被中断，请重试")
    default:
      break
    }
  }

  /// JS 侧错误名翻译成用户能懂的话, 原始细节只进日志。
  private static func userFacingFailure(_ detail: String) -> String {
    Logger.statistics.error("web audio capture failed: \(detail)")
    if detail.contains("NotAllowedError") || detail.contains("Permission") {
      return "麦克风权限未开启，请到栖字设置「语音输入」里授权"
    }
    if detail.contains("NotFoundError") {
      return "没有可用的麦克风"
    }
    return "语音采集启动失败，请重试"
  }

  // MARK: - 采集页面 (JS)

  private static let page = """
    <!doctype html>
    <html><head><meta charset="utf-8"></head><body>
    <script>
    'use strict';
    const TARGET_RATE = 16000;
    const post = (msg) => {
      try { window.webkit.messageHandlers.qiziCapture.postMessage(msg); } catch (e) {}
    };
    // Int16Array -> base64 (分块拼, 免 apply 参数上限)
    const encodePCM = (samples) => {
      const bytes = new Uint8Array(samples.buffer, samples.byteOffset, samples.length * 2);
      let binary = '';
      const CHUNK = 0x8000;
      for (let i = 0; i < bytes.length; i += CHUNK) {
        binary += String.fromCharCode.apply(null, bytes.subarray(i, i + CHUNK));
      }
      return btoa(binary);
    };

    let lastHeartbeat = performance.now();
    window.qiziCaptureHeartbeat = () => { lastHeartbeat = performance.now(); };

    let activeCleanup = null;
    window.qiziStopCapture = () => { if (activeCleanup) activeCleanup(); };

    window.qiziStartCapture = async () => {
      if (activeCleanup) return;
      let stopped = false;
      let stream = null, context = null, source = null, processor = null, sink = null;
      let watchdog = null;
      const audioSession = navigator.audioSession || null;
      const previousSessionType = audioSession ? audioSession.type : null;

      const cleanup = () => {
        if (stopped) return;
        stopped = true;
        if (watchdog) clearInterval(watchdog);
        if (processor) { processor.onaudioprocess = null; try { processor.disconnect(); } catch (e) {} }
        if (source) { try { source.disconnect(); } catch (e) {} }
        if (sink) { try { sink.disconnect(); } catch (e) {} }
        if (stream) stream.getTracks().forEach((t) => t.stop());
        if (context) context.close().catch(() => {});
        if (audioSession && previousSessionType) {
          try { audioSession.type = previousSessionType; } catch (e) {}
        }
        if (activeCleanup === cleanup) activeCleanup = null;
      };
      const interrupted = (reason) => {
        if (stopped) return;
        cleanup();
        post({ type: 'interrupted', reason: String(reason) });
      };
      activeCleanup = cleanup;

      try {
        if (audioSession) { try { audioSession.type = 'play-and-record'; } catch (e) {} }
        // AudioContext 创建/resume 与 getUserMedia 并行, 不串行等:
        // 旧顺序把两段启动延迟叠加, 开头音频全落在空窗里。
        context = new AudioContext({ latencyHint: 'interactive' });
        const resumePromise = context.resume().catch(() => {});
        // echoCancellation/autoGainControl 关: 无播放无回声可消;
        // AGC 增益爬升要 1-2 秒, 头几字音量太低识别器当没说话,
        // 是「前 1-2 秒不转文字」的第二成因。音量由原生灵敏度
        // 增益档位管。noiseSuppression 保留。
        stream = await navigator.mediaDevices.getUserMedia({
          audio: { echoCancellation: false, noiseSuppression: true, autoGainControl: false },
          video: false
        });
        if (stopped) { stream.getTracks().forEach((t) => t.stop()); cleanup(); return; }
        const track = stream.getAudioTracks()[0];
        if (track) track.onended = () => interrupted('track-ended');

        await resumePromise;
        if (stopped) { cleanup(); return; }

        source = context.createMediaStreamSource(stream);
        processor = context.createScriptProcessor(1024, 1, 1);
        sink = context.createGain();
        sink.gain.value = 0;
        source.connect(processor);
        processor.connect(sink);
        sink.connect(context.destination);

        context.onstatechange = () => {
          if (context.state !== 'running') interrupted('context-' + context.state);
        };
        if (audioSession) {
          audioSession.onstatechange = () => {
            if (audioSession.state === 'interrupted') interrupted('audio-session');
          };
        }
        window.addEventListener('pagehide', () => interrupted('pagehide'), { once: true });

        // 死人开关: 原生心跳停了 (键盘收起/扩展挂起) 就自己停麦。
        lastHeartbeat = performance.now();
        watchdog = setInterval(() => {
          if (performance.now() - lastHeartbeat > 3000) interrupted('heartbeat-expired');
        }, 500);

        // 降采样到 16kHz: 按步长取窗口均值 (简单抗混叠), 转 Int16。
        const step = context.sampleRate / TARGET_RATE;
        let carrySum = 0, carryCount = 0, carryPos = 0;
        processor.onaudioprocess = (event) => {
          const input = event.inputBuffer.getChannelData(0);
          const capacity = Math.ceil(input.length / step) + 1;
          const output = new Int16Array(capacity);
          let written = 0, energy = 0;
          for (let i = 0; i < input.length; i++) {
            const sample = input[i];
            energy += sample * sample;
            carrySum += sample;
            carryCount += 1;
            carryPos += 1;
            if (carryPos >= step) {
              carryPos -= step;
              const averaged = carrySum / carryCount;
              output[written++] = Math.max(-1, Math.min(1, averaged)) * 32767;
              carrySum = 0;
              carryCount = 0;
            }
          }
          if (written > 0) {
            post({
              type: 'audio',
              data: encodePCM(output.subarray(0, written)),
              rms: Math.sqrt(energy / input.length)
            });
          }
        };
        post({ type: 'started', sampleRate: context.sampleRate });
      } catch (error) {
        if (stopped) return;
        cleanup();
        post({ type: 'failed', reason: (error && error.name ? error.name : 'Error') + ': ' + (error && error.message ? error.message : '') });
      }
    };

    post({ type: 'ready' });
    </script>
    </body></html>
    """
}

// MARK: - WKUIDelegate / WKNavigationDelegate

extension WebAudioCapture: WKUIDelegate, WKNavigationDelegate {
  /// 跳过 WebKit 按源弹窗, 直接放行麦克风 (App 级权限仍由系统管,
  /// 用户已在主 App 授权; 没授权时 getUserMedia 会失败并走 failed)。
  func webView(
    _ webView: WKWebView,
    requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo,
    type: WKMediaCaptureType,
    decisionHandler: @escaping (WKPermissionDecision) -> Void
  ) {
    decisionHandler(type == .microphone ? .grant : .deny)
  }

  /// WebContent 进程被杀 (内存压力): 标记未就绪并重载页面,
  /// 正在采集的话如实报中断, 不假装还在录。
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    isReady = false
    finish(reason: "语音采集被系统中断，请重试")
    loadPage()
  }
}

/// 打破 WKUserContentController 对 handler 的强引用环。
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
  weak var target: WebAudioCapture?

  init(target: WebAudioCapture) {
    self.target = target
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    target?.handleMessage(message.body)
  }
}
