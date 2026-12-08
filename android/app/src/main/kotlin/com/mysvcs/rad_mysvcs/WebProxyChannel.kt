package com.mysvcs.rad_mysvcs

import android.os.Handler
import android.os.Looper
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

/**
 * صفحة الجهاز عبر «الدرع» (٨ ديسمبر ٢٠٢٦): متصفّح التطبيق إلى وسيطها المحلّيّ (SOCKS على 127.0.0.1) ما دامت مفتوحة، ثمّ يُرفع —
 * lib/core/net/web_proxy.dart و lib/core/net/device_web_relay.dart. ProxyController من androidx.webkit (WebView 72 فما فوق)؛
 * ما لا يدعمه ⇒ false فتبقى الصفحة مباشرةً.
 */
class WebProxyChannel(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.mysvcs.rad_mysvcs/webproxy")
    private val main = Handler(Looper.getMainLooper())
    private val onMain = Executor { r -> main.post(r) }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "set" -> set(call.argument<Int>("port") ?: 0, result)
                "clear" -> clear(result)
                else -> result.notImplemented()
            }
        }
    }

    private fun set(port: Int, result: MethodChannel.Result) {
        if (port <= 0 || !WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
            result.success(false)
            return
        }
        // «socks» = SOCKS4 بمحرّك WebView (عناوين الأجهزة IPv4 فيكفي)؛ ويُجرَّب socks5 إن رُفض المخطّط
        for (scheme in listOf("socks", "socks5")) {
            val config = try {
                ProxyConfig.Builder().addProxyRule("$scheme://127.0.0.1:$port").build()
            } catch (e: Exception) {
                null
            } ?: continue
            try {
                ProxyController.getInstance().setProxyOverride(config, onMain) { result.success(true) }
                return
            } catch (e: Exception) {
                // المخطّط التالي
            }
        }
        result.success(false)
    }

    private fun clear(result: MethodChannel.Result) {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
            result.success(null)
            return
        }
        try {
            ProxyController.getInstance().clearProxyOverride(onMain) { result.success(null) }
        } catch (e: Exception) {
            result.success(null)
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
    }
}
