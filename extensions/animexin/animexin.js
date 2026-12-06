// VyseTV AnimeXin extension: searches animexin.dev, resolves episodes (or movies),
// and extracts direct streams from Odysee, Dailymotion, and Ok.ru mirrors.

var BASES = ['https://animexin.dev', 'https://animexin.vip'];
var UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

function _decodeEntities(s) {
  return String(s || '')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#0?39;/g, "'")
    .replace(/&#x2F;/gi, '/');
}

function _decodeBase64(b64) {
  try {
    return atob(String(b64 || '').trim());
  } catch (e) {
    return '';
  }
}

function _parseSearchArticles(html) {
  var items = [];
  var re = /<article[^>]*class="[^"]*\bbs\b[^"]*"[^>]*>([\s\S]*?)<\/article>/gi;
  var m;
  while ((m = re.exec(html))) {
    var block = m[1];
    var a = /<a[^>]+href="(https?:\/\/[^"]+)"[^>]*>/i.exec(block);
    if (!a) continue;
    var url = a[1];
    var titleMatch = /title="([^"]+)"/i.exec(a[0]) || /<h2[^>]*>([\s\S]*?)<\/h2>/i.exec(block) || /<div class="tt"[^>]*>([\s\S]*?)<\/div>/i.exec(block);
    var rawTitle = titleMatch ? _decodeEntities(titleMatch[1].replace(/<[^>]+>/g, '')).trim() : '';
    if (!rawTitle) continue;
    items.push({ name: rawTitle, url: url });
  }
  return items;
}

function _pickEpisodeUrl(seriesHtml, episodeNum, isTv) {
  var epList = [];
  var ulMatch = /<div[^>]*class="[^"]*eplister[^"]*"[^>]*>[\s\S]*?(<ul[\s\S]*?<\/ul>)/i.exec(seriesHtml);
  var scope = ulMatch ? ulMatch[1] : seriesHtml;
  var re = /<li[^>]*>[\s\S]*?<a[^>]+href="(https?:\/\/[^"]+)"[^>]*>([\s\S]*?)<\/a>/gi;
  var m;
  while ((m = re.exec(scope))) {
    var href = m[1];
    var inner = m[2];
    if (!/animexin\./i.test(href)) continue;
    var numMatch = /<div[^>]*class="[^"]*epl-num[^"]*"[^>]*>([^<]+)<\/div>/i.exec(inner);
    var num = numMatch ? parseFloat(numMatch[1].trim()) : NaN;
    if (isNaN(num)) {
      var slugNum = /-episode-(\d+(?:\.\d+)?)/i.exec(href);
      if (slugNum) num = parseFloat(slugNum[1]);
    }
    epList.push({ url: href, num: num });
  }
  if (!isTv && epList.length) return epList[0].url;
  var target = Number(episodeNum || 1);
  for (var i = 0; i < epList.length; i++) {
    if (epList[i].num === target) return epList[i].url;
  }
  return null;
}

function _extractMirrors(epHtml) {
  var mirrors = [];
  var sel = /<select[^>]*class="[^"]*mirror[^"]*"[^>]*>([\s\S]*?)<\/select>/i.exec(epHtml);
  if (sel) {
    var optRe = /<option[^>]*value="([^"]*)"[^>]*>([\s\S]*?)<\/option>/gi;
    var m;
    while ((m = optRe.exec(sel[1]))) {
      var b64 = m[1].trim();
      var label = _decodeEntities(m[2].replace(/<[^>]+>/g, '')).trim();
      if (!b64) continue;
      var decoded = _decodeBase64(b64);
      var src = /src=["']([^"']+)["']/i.exec(decoded);
      if (src) {
        var u = src[1].trim();
        if (u.indexOf('//') === 0) u = 'https:' + u;
        mirrors.push({ label: label, embedUrl: _decodeEntities(u) });
      }
    }
  }
  if (!mirrors.length) {
    var iframeRe = /<iframe[^>]+src=["']([^"']+)["']/gi;
    var im;
    while ((im = iframeRe.exec(epHtml))) {
      var iu = im[1].trim();
      if (iu.indexOf('//') === 0) iu = 'https:' + iu;
      if (/^https?:\/\//i.test(iu)) mirrors.push({ label: 'Default Player', embedUrl: _decodeEntities(iu) });
    }
  }
  return mirrors;
}

function _audioFromLabel(label) {
  var low = String(label || '').toLowerCase();
  if (low.indexOf('indones') >= 0 || /\bindo\b/.test(low)) return 'Indonesian';
  if (low.indexOf('english') >= 0 || /\beng\b/.test(low)) return 'English Sub';
  if (low.indexOf('all sub') >= 0) return 'Multi Sub';
  return undefined;
}

async function _resolveDailymotion(embedUrl, label, referer) {
  var m = /[?&]video=([a-zA-Z0-9]+)|\/embed\/video\/([a-zA-Z0-9]+)|\/video\/([a-zA-Z0-9]+)/.exec(embedUrl);
  if (!m) return [];
  var id = m[1] || m[2] || m[3];
  var r = await http('https://www.dailymotion.com/player/metadata/video/' + id, {
    method: 'GET',
    headers: { 'User-Agent': UA, Referer: 'https://geo.dailymotion.com/' },
    timeout: 10000,
  });
  if (r.status !== 200 || !r.text) return [];
  try {
    var j = JSON.parse(r.text);
    var quals = j.qualities || {};
    var out = [];
    var order = ['2160', '1440', '1080', '720', '480', 'auto'];
    for (var i = 0; i < order.length; i++) {
      var qKey = order[i];
      var arr = quals[qKey];
      if (!arr || !arr.length) continue;
      for (var k = 0; k < arr.length; k++) {
        var u = arr[k].url;
        if (!u) continue;
        out.push({
          url: u,
          type: 'hls',
          quality: qKey === 'auto' ? 'Auto' : qKey + 'p',
          server: 'AnimeXin · Dailymotion',
          label: label,
          audio: _audioFromLabel(label),
          headers: { Referer: 'https://www.dailymotion.com/', Origin: 'https://www.dailymotion.com' },
        });
        return out;
      }
    }
  } catch (e) {}
  return [];
}

async function _resolveOdysee(embedUrl, label) {
  var r = await http(embedUrl, { method: 'GET', headers: { 'User-Agent': UA }, timeout: 10000 });
  if (r.status !== 200 || !r.text) return [];
  var m = /(https:\/\/player\.odycdn\.com\/[^"'\\\s<>]+\.(?:mp4|m3u8)[^"'\\\s<>]*)/i.exec(r.text);
  if (!m) return [];
  var u = _decodeEntities(m[1]);
  return [{
    url: u,
    type: u.indexOf('.m3u8') >= 0 ? 'hls' : 'mp4',
    quality: 'HD',
    server: 'AnimeXin · Odysee',
    label: label,
    audio: _audioFromLabel(label),
  }];
}

async function _resolveOkRu(embedUrl, label) {
  var r = await http(embedUrl, { method: 'GET', headers: { 'User-Agent': UA, Referer: 'https://ok.ru/' }, timeout: 10000 });
  if (r.status !== 200 || !r.text) return [];
  var m = /data-options="([^"]+)"/i.exec(r.text);
  if (!m) return [];
  try {
    var outer = JSON.parse(_decodeEntities(m[1]));
    var meta = JSON.parse((outer.flashvars && outer.flashvars.metadata) || '{}');
    var out = [];
    if (meta.hlsManifestUrl) {
      out.push({
        url: meta.hlsManifestUrl,
        type: 'hls',
        quality: 'Auto',
        server: 'AnimeXin · Ok.ru',
        label: label,
        audio: _audioFromLabel(label),
        headers: { Referer: 'https://ok.ru/' },
      });
    }
    if (Array.isArray(meta.videos)) {
      for (var i = meta.videos.length - 1; i >= 0; i--) {
        var v = meta.videos[i];
        if (!v || !v.url) continue;
        out.push({
          url: v.url,
          type: 'mp4',
          quality: v.name ? String(v.name).toUpperCase() : 'HD',
          server: 'AnimeXin · Ok.ru',
          label: label,
          audio: _audioFromLabel(label),
          headers: { Referer: 'https://ok.ru/' },
        });
        break;
      }
    }
    return out;
  } catch (e) {
    return [];
  }
}

async function _resolveMirror(mirror, epUrl) {
  var u = mirror.embedUrl;
  if (/dailymotion\.com|dai\.ly/i.test(u)) return _resolveDailymotion(u, mirror.label, epUrl);
  if (/odysee\.com/i.test(u)) return _resolveOdysee(u, mirror.label);
  if (/ok\.ru|odnoklassniki\.ru/i.test(u)) return _resolveOkRu(u, mirror.label);
  return [];
}

async function getStreams(q) {
  for (var b = 0; b < BASES.length; b++) {
    var base = BASES[b];
    var hit = await searchBest(q, async function (text) {
      var r = await http(base + '/?s=' + encodeURIComponent(text), {
        method: 'GET',
        headers: { 'User-Agent': UA },
        timeout: 10000,
      });
      if (r.status !== 200 || !r.text) return [];
      return _parseSearchArticles(r.text);
    }, function (item) { return item.name; });

    if (!hit) continue;

    var seriesRes = await http(hit.url, { method: 'GET', headers: { 'User-Agent': UA }, timeout: 10000 });
    if (seriesRes.status !== 200 || !seriesRes.text) continue;

    var targetUrl = _pickEpisodeUrl(seriesRes.text, q.episode, q.isTv);
    if (!targetUrl) {
      var directMirrors = _extractMirrors(seriesRes.text);
      if (directMirrors.length) targetUrl = hit.url;
    }
    if (!targetUrl) return [];

    var epHtml = targetUrl === hit.url
      ? seriesRes.text
      : (await http(targetUrl, { method: 'GET', headers: { 'User-Agent': UA, Referer: hit.url }, timeout: 10000 })).text;
    if (!epHtml) return [];

    var mirrors = _extractMirrors(epHtml);
    if (!mirrors.length) return [];

    var lists = await Promise.all(mirrors.slice(0, 12).map(function (m) { return _resolveMirror(m, targetUrl); }));
    var streams = [];
    for (var i = 0; i < lists.length; i++) {
      for (var k = 0; k < lists[i].length; k++) streams.push(lists[i][k]);
    }
    streams.sort(function (a, b) {
      var rank = function (s) {
        var aud = (s.audio || '').toLowerCase();
        var langScore = aud === 'english sub' ? 0 : (aud === 'multi sub' ? 1 : (aud === 'indonesian' ? 3 : 2));
        return langScore;
      };
      return rank(a) - rank(b);
    });
    return streams;
  }
  return [];
}
