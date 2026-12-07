import AppKit
import WebKit

/// Renders an HTML document offscreen with WebKit and turns it into
/// page-sized PNGs, one terminal viewport at a time.
final class Renderer: NSObject, WKNavigationDelegate {
    private enum Crop {
        case full
        case top(Int)
        case bottom(Int)
    }

    private let webView: WKWebView
    private let window: NSWindow?
    private let background: NSColor
    private var navigationFinished = false
    private var navigationError: Error?

    private let viewWidth: Int
    private let viewHeight: Int

    init(viewWidth: Int, viewHeight: Int, background: NSColor, attachToWindow: Bool) {
        self.viewWidth = viewWidth
        self.viewHeight = viewHeight
        self.background = background

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.suppressesIncrementalRendering = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let frame = NSRect(x: 0, y: 0, width: viewWidth, height: viewHeight)
        webView = WKWebView(frame: frame, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground")

        if attachToWindow {
            let panel = NSWindow(contentRect: frame,
                                 styleMask: [.borderless],
                                 backing: .buffered,
                                 defer: false)
            panel.isOpaque = false
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
            panel.contentView = webView
            panel.setFrameOrigin(NSPoint(x: -60000, y: -60000))
            panel.orderBack(nil)
            window = panel
        } else {
            window = nil
        }

        super.init()
        webView.navigationDelegate = self
    }

    deinit { window?.close() }

    // MARK: - Loading

    @discardableResult
    func load(html: String, baseURL: URL?) -> Bool {
        webView.loadHTMLString(html, baseURL: baseURL)
        pumpUntil(timeout: 20) { self.navigationFinished || self.navigationError != nil }
        return navigationError == nil && navigationFinished
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        navigationFinished = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationError = error
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationError = error
    }

    // MARK: - Measuring

    /// Wait until fonts and images have settled, then return the document height.
    func contentHeight() -> Int {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            let ready = evaluate("""
            (function () {
              if (document.readyState !== "complete") return 0;
              if (document.fonts && document.fonts.status !== "loaded") return 0;
              var images = document.images;
              for (var i = 0; i < images.length; i++) {
                if (!images[i].complete) return 0;
              }
              return 1;
            })()
            """) as? Int ?? 0
            if ready == 1 { break }
            pump(0.05)
        }
        pump(0.08)
        let height = evaluate("Math.ceil(document.body.getBoundingClientRect().height)") as? Double ?? 0
        return Int(ceil(height))
    }

    /// Render the viewport with the document scrolled to `y` and return it at
    /// exactly `width` x `height` pixels.
    func snapshot(scrollY: Int, width: Int, height: Int) -> Data? {
        capture(scrollY: scrollY, width: width, height: height, crop: .full)
    }

    /// Keep only the top `visibleHeight` pixels (a short document).
    func snapshotCropTop(scrollY: Int, width: Int, height: Int, visibleHeight: Int) -> Data? {
        capture(scrollY: scrollY, width: width, height: height, crop: .top(visibleHeight))
    }

    /// Keep only the bottom `visibleHeight` pixels (the final page of a longer
    /// document, so it ends flush with the last line of text).
    func snapshotCropBottom(scrollY: Int, width: Int, height: Int, visibleHeight: Int) -> Data? {
        capture(scrollY: scrollY, width: width, height: height, crop: .bottom(visibleHeight))
    }

    private func capture(scrollY: Int, width: Int, height: Int, crop: Crop) -> Data? {
        _ = evaluate("window.scrollTo(0, \(scrollY));")
        pump(0.06)

        guard let image = takeSnapshot() else { return nil }
        return encode(image, width: width, height: height, crop: crop)
    }

    /// Vertical extents of block-level content, in document pixels. Page breaks
    /// are chosen in the gaps between these so lines and code blocks stay whole.
    func blockRects() -> [(top: Double, bottom: Double)] {
        let script = """
        (function () {
          var tags = ["p", "pre", "li", "h1", "h2", "h3", "h4", "h5", "h6",
                      "table", "blockquote", "img", "hr", "tr", "dt", "dd",
                      "figcaption", "details", "summary"];
          var selector = tags.map(function (t) { return "article " + t; }).join(",");
          var out = [];
          document.querySelectorAll(selector).forEach(function (el) {
            var r = el.getBoundingClientRect();
            if (r.height <= 0) return;
            var extra = 0;
            if (/^H[1-6]$/.test(el.tagName)) {
              // Never leave a heading stranded at the bottom of a page.
              var lineHeight = parseFloat(getComputedStyle(el).lineHeight) || 29;
              extra = lineHeight * 1.4;
            }
            out.push([r.top + window.scrollY, r.bottom + window.scrollY + extra]);
          });
          return JSON.stringify(out);
        })()
        """
        guard let json = evaluate(script) as? String,
              let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[Double]]
        else { return [] }
        return array.compactMap { pair in
            guard pair.count == 2 else { return nil }
            return (top: pair[0], bottom: pair[1])
        }
    }

    /// Text line boxes provide a fallback when a paragraph, table or code block
    /// is taller than a viewport. Images taller than a viewport may still split.
    func lineRects() -> [(top: Double, bottom: Double)] {
        guard let pairs = evaluate("""
        (function () {
          const walker = document.createTreeWalker(document.querySelector('article'), NodeFilter.SHOW_TEXT);
          const rects = [];
          let node;
          while ((node = walker.nextNode())) {
            if (!node.textContent.trim()) continue;
            const range = document.createRange();
            range.selectNodeContents(node);
            for (const r of range.getClientRects()) {
              if (r.height > 0) rects.push([r.top + scrollY, r.bottom + scrollY]);
            }
          }
          return rects;
        })()
        """) as? [[Double]] else { return [] }
        return pairs.compactMap { $0.count == 2 ? (top: $0[0], bottom: $0[1]) : nil }
    }

    // MARK: - Diagnostics

    var viewGeometry: String {
        "\(webView.frame) bounds=\(webView.bounds) window=\(window != nil)"
    }

    func debugMetrics() -> String {
        let script = """
        (function () {
          var body = document.body.getBoundingClientRect();
          var article = document.querySelector("article");
          var rect = article ? article.getBoundingClientRect() : null;
          var last = article && article.lastElementChild ? article.lastElementChild.getBoundingClientRect() : null;
          return "body=" + Math.round(body.height) +
                 " article=" + (rect ? Math.round(rect.height) : -1) +
                 " lastBottom=" + (last ? Math.round(last.bottom) : -1) +
                 " docScroll=" + document.documentElement.scrollHeight +
                 " scrollY=" + window.scrollY +
                 " innerHeight=" + window.innerHeight +
                 " h1top=" + (document.querySelector("h1") ? Math.round(document.querySelector("h1").getBoundingClientRect().top) : -1);
        })()
        """
        return evaluate(script) as? String ?? "(none)"
    }

    // MARK: - Text

    func plainText() -> String {
        evaluate("document.body.innerText") as? String ?? ""
    }

    func selectedText(section: String?, code: Int?) -> String? {
        if let code {
            return evaluate("document.querySelectorAll('article pre code')[\(code - 1)]?.textContent ?? null") as? String
        }
        guard let section else { return plainText() }
        // Encode the title as data, never interpolate it as JavaScript source.
        guard let data = try? JSONSerialization.data(withJSONObject: [section]),
              let title = String(data: data, encoding: .utf8) else { return nil }
        return evaluate("""
        (function () {
          const headings = Array.from(document.querySelectorAll('article h1, article h2, article h3, article h4, article h5, article h6'));
          const matches = headings.filter(h => h.textContent.trim() === \(title)[0]);
          if (matches.length !== 1) return null;
          const start = matches[0];
          const next = headings.slice(headings.indexOf(start) + 1)
            .find(h => Number(h.tagName[1]) <= Number(start.tagName[1]));
          const range = document.createRange();
          range.setStartBefore(start);
          if (next) range.setEndBefore(next);
          else range.setEnd(document.querySelector('article'), document.querySelector('article').childNodes.length);
          const container = document.createElement('div');
          container.appendChild(range.cloneContents());
          document.body.appendChild(container);
          const text = container.innerText;
          container.remove();
          return text.trim();
        })()
        """) as? String
    }

    // MARK: - Snapshot plumbing

    private func takeSnapshot() -> NSImage? {
        var result: NSImage?
        var done = false
        let configuration = WKSnapshotConfiguration()
        configuration.rect = webView.bounds
        configuration.afterScreenUpdates = false
        webView.takeSnapshot(with: configuration) { image, _ in
            result = image
            done = true
        }
        pumpUntil(timeout: 20) { done }
        return result
    }

    /// Scale the snapshot to `width` x `height` pixels, optionally keeping only
    /// the top or bottom part of the viewport.
    private func encode(_ image: NSImage, width: Int, height: Int, crop: Crop) -> Data? {
        let imageSize = image.size
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }

        // NSImage coordinates put the origin at the bottom left, so the top of
        // the page is the end of the rectangle.
        var source = NSRect(x: 0, y: 0, width: imageSize.width, height: imageSize.height)
        switch crop {
        case .full:
            break
        case .top(let cssPixels):
            let h = min(CGFloat(cssPixels), imageSize.height)
            source = NSRect(x: 0, y: imageSize.height - h, width: imageSize.width, height: h)
        case .bottom(let cssPixels):
            let h = min(CGFloat(cssPixels), imageSize.height)
            source = NSRect(x: 0, y: 0, width: imageSize.width, height: h)
        }

        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: width,
                                         pixelsHigh: height,
                                         bitsPerSample: 8,
                                         samplesPerPixel: 4,
                                         hasAlpha: true,
                                         isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0,
                                         bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: width, height: height)

        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        context.cgContext.setFillColor(background.cgColor)
        context.cgContext.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let scale = CGFloat(width) / imageSize.width
        let drawHeight = min(CGFloat(height), source.height * scale)
        let destination = NSRect(x: 0, y: CGFloat(height) - drawHeight, width: CGFloat(width), height: drawHeight)
        image.draw(in: destination, from: source, operation: .sourceOver, fraction: 1)

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - Run loop helpers

    private func evaluate(_ script: String) -> Any? {
        var result: Any?
        var done = false
        webView.evaluateJavaScript(script) { value, _ in
            result = value
            done = true
        }
        pumpUntil(timeout: 20) { done }
        return result
    }

    private func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
    }

    private func pumpUntil(timeout: TimeInterval, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
    }
}
