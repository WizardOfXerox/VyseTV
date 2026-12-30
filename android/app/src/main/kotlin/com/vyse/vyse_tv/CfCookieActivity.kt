package com.vyse.vyse_tv

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/**
 * Visible interactive WebView activity (Mihon/Tadami/Mangayomi "Open in WebView" pattern) so the
 * user can complete any browser or Cloudflare check directly and return session cookies + UA.
 */
class CfCookieActivity : Activity() {
  private lateinit var webView: WebView
  private lateinit var urlLabel: TextView
  private var targetUrl: String = ""

  @SuppressLint("SetJavaScriptEnabled")
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    targetUrl = intent.getStringExtra(EXTRA_URL).orEmpty()
    if (targetUrl.isBlank()) {
      setResult(RESULT_CANCELED)
      finish()
      return
    }

    val root = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      setBackgroundColor(Color.parseColor("#0D0D14"))
      layoutParams = ViewGroup.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.MATCH_PARENT
      )
    }

    val bar = LinearLayout(this).apply {
      orientation = LinearLayout.HORIZONTAL
      gravity = Gravity.CENTER_VERTICAL
      setBackgroundColor(Color.parseColor("#161622"))
      setPadding(24, 16, 24, 16)
    }

    urlLabel = TextView(this).apply {
      text = targetUrl
      setTextColor(Color.WHITE)
      textSize = 13f
      maxLines = 1
      layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
    }

    val cancelBtn = Button(this).apply {
      text = "Cancel"
      setOnClickListener {
        setResult(RESULT_CANCELED)
        finish()
      }
    }

    val doneBtn = Button(this).apply {
      text = "Done"
      setOnClickListener { finishWithCookies() }
    }

    bar.addView(urlLabel)
    bar.addView(cancelBtn)
    bar.addView(doneBtn)

    val progress = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
      max = 100
      layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 8)
    }

    webView = WebView(this).apply {
      layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
      settings.javaScriptEnabled = true
      settings.domStorageEnabled = true
      settings.databaseEnabled = true
      settings.useWideViewPort = true
      settings.loadWithOverviewMode = true
      webChromeClient = object : WebChromeClient() {
        override fun onProgressChanged(view: WebView?, newProgress: Int) {
          progress.progress = newProgress
          progress.visibility = if (newProgress >= 100) android.view.View.GONE else android.view.View.VISIBLE
        }
      }
      webViewClient = object : WebViewClient() {
        override fun onPageFinished(view: WebView?, url: String?) {
          if (!url.isNullOrBlank()) urlLabel.text = url
        }
      }
    }

    val cm = CookieManager.getInstance()
    cm.setAcceptCookie(true)
    cm.setAcceptThirdPartyCookies(webView, true)

    root.addView(bar)
    root.addView(progress)
    root.addView(webView)
    setContentView(root)
    webView.loadUrl(targetUrl)
  }

  private fun finishWithCookies() {
    val cm = CookieManager.getInstance()
    cm.flush()
    val current = webView.url ?: targetUrl
    val cookie = cm.getCookie(current) ?: cm.getCookie(targetUrl).orEmpty()
    val host = Uri.parse(current).host ?: Uri.parse(targetUrl).host.orEmpty()
    val ua = webView.settings.userAgentString.orEmpty()
    val data = Intent()
      .putExtra(EXTRA_HOST, host)
      .putExtra(EXTRA_COOKIE, cookie)
      .putExtra(EXTRA_UA, ua)
    setResult(RESULT_OK, data)
    finish()
  }

  override fun onDestroy() {
    if (::webView.isInitialized) webView.destroy()
    super.onDestroy()
  }

  companion object {
    const val EXTRA_URL = "url"
    const val EXTRA_HOST = "host"
    const val EXTRA_COOKIE = "cookie"
    const val EXTRA_UA = "userAgent"
  }
}
