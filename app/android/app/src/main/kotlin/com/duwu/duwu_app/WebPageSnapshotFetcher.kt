package com.duwu.duwu_app

import android.annotation.SuppressLint
import android.app.Activity
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Loads a public e-commerce share URL in a short-lived invisible WebView so
 * client-side rendered (CSR) share pages such as Xiaohongshu goods-detail can
 * render their public product title, price, specs, and main product photos.
 *
 * Strictly read-only: blocks app-scheme hijacks and immediately stops if a
 * login wall or CAPTCHA gate is detected without attempting any bypass.
 */
object WebPageSnapshotFetcher {
    private const val EXTRACT_JS = """
        (function() {
          try {
            var title = (document.title || '').trim();
            var ogTitleEl = document.querySelector('meta[property="og:title"]');
            if (ogTitleEl && ogTitleEl.content && ogTitleEl.content.trim().length > title.length) {
              title = ogTitleEl.content.trim();
            }
            var rawText = (document.body && document.body.innerText) ? document.body.innerText : '';
            var lines = rawText.split(/\r?\n/).map(function(s){ return s.trim(); }).filter(function(s){ return s.length > 0; });
            var seenLines = {};
            var cleanLines = [];
            for (var i = 0; i < lines.length; i++) {
              if (!seenLines[lines[i]]) {
                seenLines[lines[i]] = true;
                cleanLines.push(lines[i]);
              }
            }
            var bodyText = cleanLines.join('\n').slice(0, 2800);

            var imgs = [];
            var seenImg = {};
            function pushImg(src, area) {
              if (!src || typeof src !== 'string') return;
              src = src.trim();
              if (src.indexOf('//') === 0) src = 'https:' + src;
              if (src.indexOf('http://') !== 0 && src.indexOf('https://') !== 0) return;
              var low = src.toLowerCase();
              if (low.indexOf('favicon') >= 0 || low.indexOf('logo') >= 0 || low.indexOf('avatar') >= 0 ||
                  low.indexOf('qrcode') >= 0 || low.indexOf('sprite') >= 0 || low.indexOf('captcha') >= 0 ||
                  low.indexOf('.svg') >= 0 || low.indexOf('.ico') >= 0 || low.indexOf('1x1') >= 0) {
                return;
              }
              if (seenImg[src]) return;
              seenImg[src] = true;
              imgs.push({ url: src, area: area || 0 });
            }

            var imgEls = document.querySelectorAll('img');
            for (var j = 0; j < imgEls.length; j++) {
              var el = imgEls[j];
              var src = el.currentSrc || el.src || el.getAttribute('data-src') || el.getAttribute('data-original') || '';
              var rect = el.getBoundingClientRect();
              var w = Math.max(el.naturalWidth || 0, rect.width || 0);
              var h = Math.max(el.naturalHeight || 0, rect.height || 0);
              if (w >= 120 && h >= 120) {
                pushImg(src, w * h);
              } else if (src && (src.indexOf('xhscdn.com') >= 0 || src.indexOf('alicdn.com') >= 0 || src.indexOf('360buyimg.com') >= 0) &&
                         src.indexOf('avatar') < 0 && src.indexOf('icon') < 0) {
                pushImg(src, 22000);
              }
            }

            var bgEls = document.querySelectorAll('[style*="background-image"]');
            for (var k = 0; k < bgEls.length; k++) {
              var bel = bgEls[k];
              var brect = bel.getBoundingClientRect();
              if (brect.width >= 120 && brect.height >= 120) {
                var bg = bel.style.backgroundImage || '';
                var m = bg.match(/url\(["']?([^"')]+)["']?\)/i);
                if (m && m[1]) pushImg(m[1], brect.width * brect.height);
              }
            }

            var ogImg = document.querySelector('meta[property="og:image"]');
            if (ogImg && ogImg.content) pushImg(ogImg.content, 50000);

            try {
              var stateObj = window.__INITIAL_STATE__ || window.__NEXT_DATA__;
              if (stateObj) {
                var stateJson = JSON.stringify(stateObj).slice(0, 120000);
                var urlMatches = stateJson.match(/https?:\/\/[^"'\\\s]+\.(?:jpg|jpeg|png|webp)(?:\?[^"'\\\s]*)?/gi) || [];
                for (var u = 0; u < urlMatches.length && u < 16; u++) {
                  pushImg(urlMatches[u], 42000);
                }
              }
            } catch (_e) {}

            imgs.sort(function(a, b){ return b.area - a.area; });
            var topImgs = imgs.slice(0, 6).map(function(x){ return x.url; });

            var lowHref = String(location.href || '').toLowerCase();
            var lowAll = (title + '\n' + bodyText).toLowerCase();
            var hasPrice = /[¥￥]\s*(?:\d{1,3}(?:,\d{3})+|\d)/.test(bodyText) || /(?:到手|券后|现价|售价|价格|京东价)\s*[¥￥]?\s*(?:\d{1,3}(?:,\d{3})+|\d)/.test(bodyText);
            var gateKeywords = ['安全验证', '人机验证', '滑块验证', '拖动下方滑块', '请完成验证', '扫码登录', '请先登录', '登录后查看', '访问受限', 'captcha', 'access denied', '京东验证', 'risk_handler', 'jdr_shields'];
            var blocked = lowHref.indexOf('risk_handler') >= 0;
            if (!blocked && !hasPrice && bodyText.length < 500) {
              for (var g = 0; g < gateKeywords.length; g++) {
                if (lowAll.indexOf(gateKeywords[g]) >= 0) {
                  blocked = true;
                  break;
                }
              }
            }

            return JSON.stringify({
              finalUrl: String(location.href || ''),
              title: title,
              pageText: blocked ? '' : bodyText,
              imageUrls: blocked ? [] : topImgs,
              blocked: blocked,
              hasPrice: hasPrice
            });
          } catch (e) {
            return JSON.stringify({ finalUrl: '', title: '', pageText: '', imageUrls: [], blocked: false, hasPrice: false });
          }
        })();
    """

    @SuppressLint("SetJavaScriptEnabled")
    fun fetch(
        activity: Activity,
        url: String,
        timeoutMs: Long = 8500L,
        onComplete: (Map<String, Any>) -> Unit,
    ) {
        val mainHandler = Handler(Looper.getMainLooper())
        mainHandler.post {
            val done = AtomicBoolean(false)
            val decor = activity.window?.decorView as? ViewGroup
            val density = activity.resources.displayMetrics.density
            val vpW = (412 * density).toInt()
            val vpH = (915 * density).toInt()

            var host: FrameLayout? = null
            var webView: WebView? = null
            var lastSnapshot: Map<String, Any> = mapOf(
                "finalUrl" to url,
                "title" to "",
                "pageText" to "",
                "imageUrls" to emptyList<String>(),
                "blocked" to false,
            )

            fun finishWith(payload: Map<String, Any>) {
                if (!done.compareAndSet(false, true)) return
                mainHandler.removeCallbacksAndMessages(null)
                try {
                    webView?.stopLoading()
                    webView?.loadUrl("about:blank")
                    webView?.webViewClient = WebViewClient()
                    webView?.webChromeClient = null
                    host?.removeAllViews()
                    if (host != null && decor != null) {
                        decor.removeView(host)
                    }
                    webView?.destroy()
                } catch (_: Exception) {
                } finally {
                    webView = null
                    host = null
                }
                onComplete(payload)
            }

            try {
                val wv = WebView(activity).apply {
                    visibility = View.INVISIBLE
                    alpha = 0f
                    isClickable = false
                    isFocusable = false
                    isFocusableInTouchMode = false
                    settings.apply {
                        javaScriptEnabled = true
                        domStorageEnabled = true
                        loadsImagesAutomatically = true
                        blockNetworkImage = false
                        mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
                        cacheMode = WebSettings.LOAD_DEFAULT
                        useWideViewPort = true
                        loadWithOverviewMode = true
                    }
                    webChromeClient = WebChromeClient()
                }
                webView = wv

                if (decor != null) {
                    val container = FrameLayout(activity).apply {
                        visibility = View.INVISIBLE
                        alpha = 0f
                        isClickable = false
                        isFocusable = false
                        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                    }
                    container.addView(wv, FrameLayout.LayoutParams(vpW, vpH))
                    decor.addView(container, ViewGroup.LayoutParams(vpW, vpH))
                    host = container
                } else {
                    wv.measure(
                        View.MeasureSpec.makeMeasureSpec(vpW, View.MeasureSpec.EXACTLY),
                        View.MeasureSpec.makeMeasureSpec(vpH, View.MeasureSpec.EXACTLY),
                    )
                    wv.layout(0, 0, vpW, vpH)
                }

                fun probeDom(attempt: Int) {
                    if (done.get()) return
                    val activeWv = webView ?: return
                    activeWv.evaluateJavascript(EXTRACT_JS) { raw ->
                        if (done.get()) return@evaluateJavascript
                        val parsed = decodeJsJsonString(raw)
                        if (parsed != null) {
                            val finalUrl = parsed.optString("finalUrl", url)
                            val title = parsed.optString("title", "")
                            val pageText = parsed.optString("pageText", "")
                            val blocked = parsed.optBoolean("blocked", false)
                            val hasPrice = parsed.optBoolean("hasPrice", false)
                            val imgArr = parsed.optJSONArray("imageUrls")
                            val imgs = mutableListOf<String>()
                            if (imgArr != null) {
                                for (i in 0 until imgArr.length()) {
                                    val s = imgArr.optString(i, "").trim()
                                    if (s.isNotEmpty()) imgs.add(s)
                                }
                            }
                            lastSnapshot = mapOf(
                                "finalUrl" to finalUrl,
                                "title" to title,
                                "pageText" to pageText,
                                "imageUrls" to imgs,
                                "blocked" to blocked,
                            )

                            if (blocked) {
                                finishWith(lastSnapshot)
                                return@evaluateJavascript
                            }
                            val richEnough = pageText.length >= 45 && (imgs.isNotEmpty() || hasPrice)
                            if (richEnough && (imgs.isNotEmpty() || attempt >= 2)) {
                                finishWith(lastSnapshot)
                                return@evaluateJavascript
                            }
                        }
                        if (attempt >= 5) {
                            finishWith(lastSnapshot)
                        } else {
                            val delayMs = when (attempt) {
                                0 -> 750L
                                1 -> 950L
                                2 -> 1050L
                                3 -> 1150L
                                else -> 1200L
                            }
                            mainHandler.postDelayed({ probeDom(attempt + 1) }, delayMs)
                        }
                    }
                }

                val probingStarted = AtomicBoolean(false)
                fun startProbingSoon(delayMs: Long) {
                    if (probingStarted.compareAndSet(false, true) && !done.get()) {
                        mainHandler.postDelayed({ probeDom(0) }, delayMs)
                    }
                }

                wv.webChromeClient = object : WebChromeClient() {
                    override fun onProgressChanged(view: WebView?, newProgress: Int) {
                        super.onProgressChanged(view, newProgress)
                        if (newProgress >= 80) {
                            startProbingSoon(900L)
                        }
                    }
                }

                wv.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(
                        view: WebView?,
                        request: WebResourceRequest?,
                    ): Boolean {
                        val scheme = request?.url?.scheme?.lowercase() ?: ""
                        // Prevent custom app-scheme deep links from hijacking the user out of Duwu
                        return scheme != "http" && scheme != "https"
                    }

                    override fun onPageFinished(view: WebView?, finishedUrl: String?) {
                        super.onPageFinished(view, finishedUrl)
                        if (!finishedUrl.isNullOrBlank() && finishedUrl != "about:blank") {
                            startProbingSoon(550L)
                        }
                    }
                }

                // Fallback start in case third-party trackers delay onPageFinished
                mainHandler.postDelayed({ startProbingSoon(0L) }, 2200L)
                mainHandler.postDelayed({ finishWith(lastSnapshot) }, timeoutMs)
                wv.loadUrl(url)
            } catch (_: Exception) {
                finishWith(lastSnapshot)
            }
        }
    }

    private fun decodeJsJsonString(raw: String?): JSONObject? {
        if (raw.isNullOrBlank() || raw == "null") return null
        return try {
            // evaluateJavascript returns a JSON-encoded string literal ("{...}")
            val unwrapped = if (raw.startsWith("\"")) {
                JSONObject("{\"v\":$raw}").getString("v")
            } else {
                raw
            }
            JSONObject(unwrapped)
        } catch (_: Exception) {
            null
        }
    }
}
