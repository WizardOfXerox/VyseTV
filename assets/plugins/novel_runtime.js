// LNReader v3 / Tadami CommonJS plugin runtime for VyseTV (loaded after vega_runtime.js).
(function () {
  if (globalThis.__novelRuntimeLoaded) return;
  globalThis.__novelRuntimeLoaded = true;

  var __storageData = (globalThis.__novelStorage && typeof globalThis.__novelStorage === 'object')
    ? globalThis.__novelStorage
    : {};

  function __clone(v) {
    if (v === undefined) return undefined;
    try { return JSON.parse(JSON.stringify(v)); } catch (_) { return v; }
  }

  function __emitStorage(op, key, val) {
    try {
      if (typeof sendMessage === 'function') {
        sendMessage('storage', JSON.stringify({ op: op, key: key, value: val }));
      }
    } catch (_) {}
  }

  var __storageApi = {
    get: function (key, parse) {
      key = String(key);
      if (!Object.prototype.hasOwnProperty.call(__storageData, key)) return undefined;
      var raw = __storageData[key];
      if (parse === false) return raw;
      if (typeof raw === 'string') {
        try { return JSON.parse(raw); } catch (_) { return raw; }
      }
      return raw;
    },
    set: function (key, value) {
      key = String(key);
      var str = typeof value === 'string' ? value : JSON.stringify(value);
      __storageData[key] = str;
      __emitStorage('set', key, str);
    },
    delete: function (key) {
      key = String(key);
      delete __storageData[key];
      __emitStorage('delete', key, null);
    },
    clearAll: function () {
      __storageData = {};
      __emitStorage('clear', '', null);
    },
    getAllKeys: function () {
      return Object.keys(__storageData);
    }
  };

  var __localStorage = {
    getItem: function (k) {
      k = String(k);
      if (!Object.prototype.hasOwnProperty.call(__storageData, k)) return null;
      return String(__storageData[k]);
    },
    setItem: function (k, v) {
      __storageData[String(k)] = String(v);
      __emitStorage('set', String(k), String(v));
    },
    removeItem: function (k) {
      delete __storageData[String(k)];
      __emitStorage('delete', String(k), null);
    },
    clear: function () {
      __storageApi.clearAll();
    },
    key: function (i) {
      var ks = Object.keys(__storageData);
      return i >= 0 && i < ks.length ? ks[i] : null;
    },
    get length() { return Object.keys(__storageData).length; }
  };
  if (typeof globalThis.localStorage === 'undefined') globalThis.localStorage = __localStorage;
  if (typeof globalThis.sessionStorage === 'undefined') globalThis.sessionStorage = __localStorage;

  if (typeof globalThis.Headers !== 'function') {
    function __Headers(init) {
      this._map = Object.create(null);
      if (init) {
        if (typeof init.forEach === 'function' && !Array.isArray(init)) {
          var self = this;
          init.forEach(function (v, k) { self.append(k, v); });
        } else if (Array.isArray(init)) {
          for (var i = 0; i < init.length; i++) {
            if (Array.isArray(init[i]) && init[i].length >= 2) this.append(init[i][0], init[i][1]);
          }
        } else if (typeof init === 'object') {
          var ks = Object.keys(init);
          for (var j = 0; j < ks.length; j++) this.set(ks[j], init[ks[j]]);
        }
      }
    }
    __Headers.prototype.set = function (k, v) { this._map[String(k).toLowerCase()] = String(v); };
    __Headers.prototype.append = function (k, v) {
      var lk = String(k).toLowerCase();
      this._map[lk] = lk in this._map ? this._map[lk] + ', ' + String(v) : String(v);
    };
    __Headers.prototype.get = function (k) {
      var lk = String(k).toLowerCase();
      return lk in this._map ? this._map[lk] : null;
    };
    __Headers.prototype.has = function (k) { return String(k).toLowerCase() in this._map; };
    __Headers.prototype.delete = function (k) { delete this._map[String(k).toLowerCase()]; };
    __Headers.prototype.forEach = function (fn, thisArg) {
      var ks = Object.keys(this._map);
      for (var i = 0; i < ks.length; i++) fn.call(thisArg, this._map[ks[i]], ks[i], this);
    };
    __Headers.prototype.entries = function () {
      var ks = Object.keys(this._map), idx = 0, map = this._map;
      return {
        next: function () {
          if (idx >= ks.length) return { done: true, value: undefined };
          var k = ks[idx++];
          return { done: false, value: [k, map[k]] };
        }
      };
    };
    globalThis.Headers = __Headers;
  }

  if (typeof globalThis.FormData !== 'function') {
    function __FormData() { this._entries = []; }
    __FormData.prototype.append = function (k, v) { this._entries.push([String(k), v == null ? '' : String(v)]); };
    __FormData.prototype.set = function (k, v) {
      k = String(k);
      this._entries = this._entries.filter(function (e) { return e[0] !== k; });
      this._entries.push([k, v == null ? '' : String(v)]);
    };
    __FormData.prototype.delete = function (k) {
      k = String(k);
      this._entries = this._entries.filter(function (e) { return e[0] !== k; });
    };
    __FormData.prototype.get = function (k) {
      k = String(k);
      for (var i = 0; i < this._entries.length; i++) if (this._entries[i][0] === k) return this._entries[i][1];
      return null;
    };
    __FormData.prototype.getAll = function (k) {
      k = String(k);
      return this._entries.filter(function (e) { return e[0] === k; }).map(function (e) { return e[1]; });
    };
    __FormData.prototype.has = function (k) { return this.get(k) !== null; };
    __FormData.prototype.forEach = function (fn, thisArg) {
      for (var i = 0; i < this._entries.length; i++) fn.call(thisArg, this._entries[i][1], this._entries[i][0], this);
    };
    __FormData.prototype.entries = function () {
      var list = this._entries, i = 0;
      return {
        next: function () { return i >= list.length ? { done: true, value: undefined } : { done: false, value: list[i++] }; }
      };
    };
    __FormData.prototype.toString = function () {
      return this._entries.map(function (e) { return encodeURIComponent(e[0]) + '=' + encodeURIComponent(e[1]); }).join('&');
    };
    globalThis.FormData = __FormData;
  }

  function __headersToPlain(src) {
    var out = {};
    if (!src) return out;
    if (src._map) {
      Object.keys(src._map).forEach(function (k) { out[k] = String(src._map[k]); });
    } else if (typeof src.forEach === 'function' && !Array.isArray(src)) {
      src.forEach(function (v, k) { out[String(k)] = String(v); });
    } else if (Array.isArray(src)) {
      for (var i = 0; i < src.length; i++) out[String(src[i][0])] = String(src[i][1]);
    } else if (typeof src === 'object') {
      Object.keys(src).forEach(function (k) { if (src[k] != null) out[k] = String(src[k]); });
    }
    return out;
  }

  function __decodeBase64Bytes(b64) {
    var raw = atob(String(b64 || ''));
    var bytes = new Uint8Array(raw.length);
    for (var i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    return bytes;
  }

  function __bytesToBase64(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
    return btoa(s);
  }

  async function __novelFetchApi(url, init, textEncoding) {
    init = init || {};
    var headers = __headersToPlain(init.headers);
    var body = init.body;
    var opts = {
      method: (init.method || 'GET').toUpperCase(),
      headers: headers,
      timeout: init.timeout || 15000
    };
    if (textEncoding || init.encoding) opts.textEncoding = String(textEncoding || init.encoding);
    if (init._binary) opts.binary = true;

    if (body != null) {
      if (typeof FormData === 'function' && body instanceof FormData) {
        opts.formEntries = body._entries.map(function (e) { return { key: e[0], value: e[1] }; });
      } else if (typeof URLSearchParams === 'function' && body instanceof URLSearchParams) {
        opts.body = body.toString();
        if (!Object.keys(headers).some(function (k) { return k.toLowerCase() === 'content-type'; })) {
          headers['Content-Type'] = 'application/x-www-form-urlencoded;charset=UTF-8';
        }
      } else if (typeof body === 'string') {
        opts.body = body;
      } else {
        opts.body = JSON.stringify(body);
      }
    }

    var r = await http(String(url), opts);
    if (!r.status) throw new Error('Network request failed: ' + (r.error || url));

    var hdrs = new globalThis.Headers(r.headers || {});
    var makeResponse = function () {
      return {
        ok: r.status >= 200 && r.status < 300,
        status: r.status,
        statusText: '',
        url: r.url || String(url),
        headers: hdrs,
        text: function () { return Promise.resolve(r.text || ''); },
        json: function () {
          return Promise.resolve().then(function () { return JSON.parse(r.text || 'null'); });
        },
        arrayBuffer: function () {
          return Promise.resolve().then(function () {
            if (r.base64) return __decodeBase64Bytes(r.base64).buffer;
            return new TextEncoder().encode(r.text || '').buffer;
          });
        },
        bytes: function () {
          return Promise.resolve().then(function () {
            if (r.base64) return __decodeBase64Bytes(r.base64);
            return new TextEncoder().encode(r.text || '');
          });
        },
        blob: function () {
          return Promise.resolve().then(function () {
            var bytes = r.base64 ? __decodeBase64Bytes(r.base64) : new TextEncoder().encode(r.text || '');
            return {
              size: bytes.length,
              type: hdrs.get('content-type') || 'application/octet-stream',
              arrayBuffer: function () { return Promise.resolve(bytes.buffer); },
              text: function () { return Promise.resolve(r.text || ''); }
            };
          });
        },
        clone: makeResponse
      };
    };
    return makeResponse();
  }

  globalThis.fetch = function (input, init) {
    if (input && typeof input === 'object' && input.url) {
      init = Object.assign({ method: input.method, headers: input.headers }, init || {});
      return __novelFetchApi(input.url, init);
    }
    return __novelFetchApi(String(input), init);
  };

  async function __fetchText(url, init, encoding) {
    var r = await __novelFetchApi(url, init, encoding);
    return r.text();
  }

  async function __fetchFile(url, init) {
    var o = Object.assign({}, init || {}, { _binary: true });
    var r = await __novelFetchApi(url, o);
    var mime = r.headers.get('content-type') || 'image/jpeg';
    var bytes = new Uint8Array(await r.arrayBuffer());
    return 'data:' + mime.split(';')[0].trim() + ';base64,' + __bytesToBase64(bytes);
  }

  // Fallback parser adapter for plugins using `new htmlparser2.Parser(handler)` via cheerio's real DOM.
  function __HtmlParser(handler, options) {
    this._handler = handler || {};
    this._options = options || {};
    this._buf = '';
  }
  __HtmlParser.prototype.write = function (chunk) {
    if (chunk != null) this._buf += String(chunk);
  };
  __HtmlParser.prototype.parseComplete = function (data) {
    this._buf = String(data || '');
    this.end();
  };
  __HtmlParser.prototype.reset = function () {
    this._buf = '';
    if (typeof this._handler.onreset === 'function') this._handler.onreset();
  };
  __HtmlParser.prototype.end = function (chunk) {
    if (chunk != null) this._buf += String(chunk);
    var h = this._handler;
    try {
      var $ = __cheerioLib.load(this._buf, Object.assign({ decodeEntities: true }, this._options), false);
      var root = $.root()[0];
      function walk(node) {
        if (!node) return;
        if (node.type === 'text') {
          if (typeof h.ontext === 'function' && node.data) h.ontext(node.data);
          return;
        }
        if (node.type === 'comment') {
          if (typeof h.oncomment === 'function') h.oncomment(node.data || '');
          return;
        }
        if (node.type === 'tag' || node.type === 'script' || node.type === 'style') {
          var name = node.name || '';
          if (typeof h.onopentag === 'function') h.onopentag(name, node.attribs || {});
          if (Array.isArray(node.children)) {
            for (var i = 0; i < node.children.length; i++) walk(node.children[i]);
          }
          if (typeof h.onclosetag === 'function') h.onclosetag(name);
          return;
        }
        if (Array.isArray(node.children)) {
          for (var j = 0; j < node.children.length; j++) walk(node.children[j]);
        }
      }
      walk(root);
      if (typeof h.onend === 'function') h.onend();
    } catch (e) {
      if (typeof h.onerror === 'function') h.onerror(e);
    } finally {
      this._buf = '';
    }
  };

  function __DomHandler(callback, options) {
    if (typeof callback === 'object' && callback !== null && typeof options !== 'function') {
      options = callback;
      callback = null;
    }
    this._callback = typeof callback === 'function' ? callback : null;
    this._options = options || {};
    this.dom = [];
    this._tagStack = [];
    var self = this;
    function pushNode(node) {
      var parent = self._tagStack.length ? self._tagStack[self._tagStack.length - 1] : null;
      node.parent = parent;
      if (parent) {
        if (!parent.children) parent.children = [];
        node.prev = parent.children.length ? parent.children[parent.children.length - 1] : null;
        if (node.prev) node.prev.next = node;
        parent.children.push(node);
      } else {
        node.prev = self.dom.length ? self.dom[self.dom.length - 1] : null;
        if (node.prev) node.prev.next = node;
        self.dom.push(node);
      }
      return node;
    }
    this.onreset = function () {
      self.dom = [];
      self._tagStack = [];
    };
    this.onopentag = function (name, attribs) {
      var node = pushNode({
        type: name === 'script' || name === 'style' ? name : 'tag',
        name: name,
        attribs: attribs || {},
        children: [],
        next: null,
        prev: null,
        parent: null
      });
      self._tagStack.push(node);
    };
    this.ontext = function (data) {
      pushNode({ type: 'text', data: String(data || ''), next: null, prev: null, parent: null });
    };
    this.oncomment = function (data) {
      pushNode({ type: 'comment', data: String(data || ''), next: null, prev: null, parent: null });
    };
    this.onclosetag = function () {
      self._tagStack.pop();
    };
    this.onerror = function (err) {
      if (self._callback) self._callback(err, self.dom);
    };
    this.onend = function () {
      if (self._callback) self._callback(null, self.dom);
    };
  }

  function __parseDocument(data, options) {
    var h = new __DomHandler(null, options);
    var p = new __HtmlParser(h, options);
    p.parseComplete(data);
    return h.dom;
  }

  function __dayjs(input) {
    var d = input instanceof Date ? new Date(input.getTime())
      : (typeof input === 'number' ? new Date(input)
      : (input ? new Date(String(input)) : new Date()));
    if (isNaN(d.getTime())) d = new Date(0);
    function pad(n) { return n < 10 ? '0' + n : String(n); }
    return {
      _d: d,
      format: function (fmt) {
        if (!fmt) return d.toISOString();
        return String(fmt)
          .replace(/YYYY/g, String(d.getFullYear()))
          .replace(/MM/g, pad(d.getMonth() + 1))
          .replace(/DD/g, pad(d.getDate()))
          .replace(/HH/g, pad(d.getHours()))
          .replace(/mm/g, pad(d.getMinutes()))
          .replace(/ss/g, pad(d.getSeconds()));
      },
      add: function (n, unit) {
        var copy = new Date(d.getTime());
        var u = String(unit || '').toLowerCase();
        if (u.indexOf('day') === 0 || u === 'd') copy.setDate(copy.getDate() + n);
        else if (u.indexOf('hour') === 0 || u === 'h') copy.setHours(copy.getHours() + n);
        else if (u.indexOf('minute') === 0 || u === 'm') copy.setMinutes(copy.getMinutes() + n);
        else if (u.indexOf('second') === 0 || u === 's') copy.setSeconds(copy.getSeconds() + n);
        else if (u.indexOf('week') === 0 || u === 'w') copy.setDate(copy.getDate() + n * 7);
        else if (u.indexOf('month') === 0 || u === 'M') copy.setMonth(copy.getMonth() + n);
        else if (u.indexOf('year') === 0 || u === 'y') copy.setFullYear(copy.getFullYear() + n);
        return __dayjs(copy);
      },
      subtract: function (n, unit) { return this.add(-n, unit); },
      toISOString: function () { return d.toISOString(); },
      valueOf: function () { return d.getTime(); },
      unix: function () { return Math.floor(d.getTime() / 1000); },
      fromNow: function () { return d.toISOString().slice(0, 10); },
      isValid: function () { return !isNaN(d.getTime()); }
    };
  }
  __dayjs.extend = function () { return __dayjs; };
  __dayjs.unix = function (sec) { return __dayjs(Number(sec) * 1000); };
  __dayjs.locale = function () { return 'en'; };
  __dayjs.default = __dayjs;

  function __escapeHtml(s) {
    return String(s || '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function __proseMirrorToHtml(doc) {
    if (!doc) return '';
    if (typeof doc === 'string') return doc;
    function marksWrap(text, marks) {
      var out = __escapeHtml(text);
      if (!Array.isArray(marks)) return out;
      for (var i = 0; i < marks.length; i++) {
        var m = marks[i];
        if (!m) continue;
        switch (m.type) {
          case 'bold':
          case 'strong': out = '<strong>' + out + '</strong>'; break;
          case 'italic':
          case 'em': out = '<em>' + out + '</em>'; break;
          case 'underline':
          case 'u': out = '<u>' + out + '</u>'; break;
          case 'strike':
          case 's': out = '<s>' + out + '</s>'; break;
          case 'code': out = '<code>' + out + '</code>'; break;
          case 'link':
            var href = m.attrs && m.attrs.href ? __escapeHtml(m.attrs.href) : '#';
            out = '<a href="' + href + '">' + out + '</a>';
            break;
        }
      }
      return out;
    }
    function render(node) {
      if (!node) return '';
      if (node.type === 'text') return marksWrap(node.text || '', node.marks);
      var inner = Array.isArray(node.content) ? node.content.map(render).join('') : '';
      switch (node.type) {
        case 'doc': return inner;
        case 'paragraph': return '<p>' + (inner || '<br>') + '</p>';
        case 'heading':
          var lvl = Math.min(Math.max((node.attrs && node.attrs.level) || 2, 1), 6);
          return '<h' + lvl + '>' + inner + '</h' + lvl + '>';
        case 'blockquote': return '<blockquote>' + inner + '</blockquote>';
        case 'codeBlock': return '<pre><code>' + inner + '</code></pre>';
        case 'bulletList': return '<ul>' + inner + '</ul>';
        case 'orderedList': return '<ol>' + inner + '</ol>';
        case 'listItem': return '<li>' + inner + '</li>';
        case 'horizontalRule': return '<hr>';
        case 'hardBreak': return '<br>';
        case 'image':
          var src = node.attrs && node.attrs.src ? __escapeHtml(node.attrs.src) : '';
          return src ? '<img src="' + src + '">' : '';
        default: return inner;
      }
    }
    return render(doc);
  }

  var __novelStatus = {
    Unknown: 'Unknown',
    Ongoing: 'Ongoing',
    Completed: 'Completed',
    Licensed: 'Licensed',
    PublishingFinished: 'Publishing Finished',
    Cancelled: 'Cancelled',
    OnHiatus: 'On Hiatus',
    STUB: 'STUB',
    Inactive: 'Inactive'
  };

  var __pluginError = {
    Captcha: 'Captcha error, please open in webview',
    Cloudflare: 'Cloudflare is blocking requests. Try again later.',
    RateLimited: 'Too many requests (429). Please try again later.',
    Forbidden: 'Access denied (403).',
    NotFound: 'Not found (404).',
    ServerError: 'Server error.',
    NetworkError: 'Network error.',
    InvalidResponse: 'Invalid response.',
    ParseError: 'Parse error.',
    Unsupported: 'Unsupported.',
    Unknown: 'Unknown error.'
  };

  function __createPluginError(code, opts) {
    opts = opts || {};
    var err = new Error(opts.message || __pluginError[code] || String(code || 'Plugin error'));
    err.code = code;
    err.status = opts.status;
    err.url = opts.url;
    return err;
  }

  function __httpError(status, message, url) {
    var code = status === 403 ? __pluginError.Forbidden
      : status === 404 ? __pluginError.NotFound
      : status === 429 ? __pluginError.RateLimited
      : status >= 500 ? __pluginError.ServerError
      : __pluginError.NetworkError;
    return __createPluginError(code, { status: status, message: message || ('HTTP ' + status), url: url });
  }

  var __pluginErrorMod = {
    PluginError: __pluginError,
    NovelStatus: __novelStatus,
    createPluginError: __createPluginError,
    httpError: __httpError,
    checkResponse: function (res, opts) {
      if (res && (res.ok || (opts && opts.search && res.status === 404))) return res;
      if (res && res.status === 404 && opts && opts.notFoundCode) {
        throw __createPluginError(opts.notFoundCode, { status: res.status, message: res.statusText, url: res.url });
      }
      throw __httpError(res ? res.status : 0, opts && opts.message, res && res.url);
    },
    isChallengeHtml: function (html, reqUrl, finalUrl) {
      var s = String(html || '');
      if (/<div[^>]+id=["']?cf-browser-verification["']?/i.test(s)) return true;
      var m = s.match(/<title[^>]*>([^<]*)<\/title>/i);
      var title = m ? m[1].trim().toLowerCase() : '';
      if (!title) return false;
      return title === 'just a moment...' ||
        title === 'one moment...' ||
        title === 'un instant...' ||
        title === 'bot verification' ||
        title === 'you are being redirected...' ||
        title === 'redirecting...' ||
        title === 'attention required! | cloudflare' ||
        /\bcloudflare\b/i.test(title);
    },
    assertNoChallenge: function (html, reqUrl, finalUrl, msg) {
      if (__pluginErrorMod.isChallengeHtml(html, reqUrl, finalUrl)) {
        var st = typeof reqUrl === 'number' ? reqUrl : 403;
        var u = typeof finalUrl === 'string' && finalUrl ? finalUrl : (typeof reqUrl === 'string' ? reqUrl : undefined);
        throw __createPluginError(__pluginError.Cloudflare, { status: st, message: msg, url: u });
      }
    },
    isPluginError: function (e) { return !!(e instanceof Error && e.code); }
  };

  var __filterTypes = {
    TextInput: 'Text',
    Picker: 'Picker',
    CheckboxGroup: 'Checkbox',
    Switch: 'Switch',
    ExcludableCheckboxGroup: 'XCheckbox'
  };

  var __isAbsoluteUrl = function (u) {
    return /^([a-z][a-z\d+\-.]*:)?\/\//i.test(String(u || ''));
  };

  function __urlencode(str) { return encodeURIComponent(String(str == null ? '' : str)); }
  __urlencode.encode = __urlencode;
  __urlencode.decode = function (str) { return decodeURIComponent(String(str == null ? '' : str)); };

  var __aesStub = {
    encrypt: function () { throw new Error('@libs/aes encrypt is not supported in JS runtime'); },
    decrypt: function () { throw new Error('@libs/aes decrypt is not supported in JS runtime'); }
  };

  var __cheerioCompat = Object.assign({}, __cheerioLib, {
    default: __cheerioLib,
    load: function (content, options, isDocument) {
      return __cheerioLib.load(String(content == null ? '' : content), options, isDocument);
    }
  });

  var __moduleRegistry = {
    'cheerio': __cheerioCompat,
    'axios': __axiosLib,
    'htmlparser2': { Parser: __HtmlParser, DomHandler: __DomHandler, parseDocument: __parseDocument },
    'domhandler': { DomHandler: __DomHandler, default: __DomHandler },
    'dayjs': __dayjs,
    'dayjs/plugin/relativeTime': function () {},
    'urlencode': __urlencode,
    '@libs/fetch': {
      fetchApi: __novelFetchApi,
      fetchText: __fetchText,
      fetchFile: __fetchFile,
      fetchProto: function () { throw new Error('fetchProto is not supported'); },
      default: __novelFetchApi
    },
    '@libs/storage': {
      Storage: __storageApi,
      storage: __storageApi,
      localStorage: __localStorage,
      sessionStorage: __localStorage,
      default: __storageApi
    },
    '@libs/novelStatus': { NovelStatus: __novelStatus, default: __novelStatus },
    '@libs/pluginError': __pluginErrorMod,
    '@libs/filterInputs': { FilterTypes: __filterTypes, default: __filterTypes },
    '@libs/defaultCover': { defaultCover: '', default: '' },
    '@libs/isAbsoluteUrl': { isUrlAbsolute: __isAbsoluteUrl, isAbsoluteUrl: __isAbsoluteUrl, default: __isAbsoluteUrl },
    '@libs/proseMirrorToHtml': { proseMirrorToHtml: __proseMirrorToHtml, default: __proseMirrorToHtml },
    '@libs/aes': __aesStub,
    '@libs/utils': {
      sleep: function (ms) { return new Promise(function (r) { setTimeout(r, ms || 0); }); },
      parseDate: function (s) { return s ? String(s) : undefined; }
    },
    '@/types/constants': {
      isUrlAbsolute: __isAbsoluteUrl,
      defaultCover: '',
      NovelStatus: __novelStatus,
      FilterTypes: __filterTypes
    }
  };

  globalThis.exports = {};
  globalThis.module = { exports: globalThis.exports };
  globalThis.require = function (name) {
    if (Object.prototype.hasOwnProperty.call(__moduleRegistry, name)) {
      return __moduleRegistry[name];
    }
    var clean = String(name || '').replace(/^\.\//, '');
    if (Object.prototype.hasOwnProperty.call(__moduleRegistry, clean)) {
      return __moduleRegistry[clean];
    }
    if (typeof console !== 'undefined') console.warn('novel_runtime: unknown require(' + name + ')');
    return {};
  };

  function __getPlugin() {
    if (globalThis.__novelPlugin) return globalThis.__novelPlugin;
    var modEx = globalThis.module && globalThis.module.exports;
    var ex = (modEx && (typeof modEx !== 'object' || Object.keys(modEx).length > 0 || modEx.default !== undefined))
      ? modEx
      : globalThis.exports;
    for (var depth = 0; depth < 3 && ex && ex.default !== undefined; depth++) {
      ex = ex.default;
    }
    if (typeof ex === 'function') ex = new ex();
    if (!ex || typeof ex !== 'object') throw new Error('Novel plugin did not export a plugin instance');
    globalThis.__novelPlugin = ex;
    return ex;
  }

  function __absUrl(site, raw) {
    if (!raw) return '';
    var s = String(raw).trim();
    if (!s || /^data:/i.test(s) || /^https?:/i.test(s)) return s;
    if (s.indexOf('//') === 0) return 'https:' + s;
    if (!site) return s;
    try { return new URL(s, String(site)).toString(); } catch (_) { return s; }
  }

  function __normNovels(site, list) {
    if (!Array.isArray(list)) return [];
    return list
      .filter(function (x) { return x && typeof x.path === 'string' && x.path; })
      .map(function (x) {
        return {
          name: String(x.name || x.title || 'Untitled'),
          path: String(x.path),
          cover: __absUrl(site, x.cover)
        };
      });
  }

  function __normChapters(list) {
    if (!Array.isArray(list)) return [];
    return list
      .filter(function (c) { return c && typeof c.path === 'string' && c.path; })
      .map(function (c) {
        return {
          name: String(c.name || c.title || 'Chapter'),
          path: String(c.path),
          releaseTime: c.releaseTime == null ? '' : String(c.releaseTime),
          chapterNumber: typeof c.chapterNumber === 'number' ? c.chapterNumber : null,
          page: c.page == null ? null : String(c.page)
        };
      });
  }

  globalThis.__novelInfo = async function () {
    var p = __getPlugin();
    return {
      id: String(p.id || ''),
      name: String(p.name || ''),
      site: String(p.site || ''),
      version: String(p.version || ''),
      icon: __absUrl(p.site, p.icon),
      hasFilters: !!(p.filters && typeof p.filters === 'object' && Object.keys(p.filters).length > 0),
      filters: p.filters ? __clone(p.filters) : {},
      hasResolveUrl: typeof p.resolveUrl === 'function',
      imageRequestInit: p.imageRequestInit ? __clone(p.imageRequestInit) : null
    };
  };

  globalThis.__novelPopular = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var page = Number(q.page) || 1;
    var opts = {
      showLatestNovels: !!q.latest,
      filters: (q.filters && typeof q.filters === 'object') ? q.filters : {}
    };
    if (!opts.showLatestNovels && !Object.keys(opts.filters).length && p.filters && typeof p.filters === 'object') {
      var defaults = {};
      Object.keys(p.filters).forEach(function (k) {
        if (p.filters[k] && p.filters[k].value !== undefined) {
          defaults[k] = { type: p.filters[k].type, value: p.filters[k].value };
        }
      });
      opts.filters = defaults;
    }
    var list = await p.popularNovels(page, opts);
    return { items: __normNovels(p.site, list) };
  };

  globalThis.__novelSearch = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var list = await p.searchNovels(String(q.query || ''), Number(q.page) || 1, q.filters || {});
    return { items: __normNovels(p.site, list) };
  };

  globalThis.__novelDetails = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var n = await p.parseNovel(String(q.path || ''));
    if (!n || typeof n !== 'object') throw new Error('parseNovel returned empty result');
    var genres = Array.isArray(n.genres)
      ? n.genres.map(function (g) { return String(g); })
      : (typeof n.genres === 'string' && n.genres.trim()
          ? n.genres.split(',').map(function (g) { return g.trim(); }).filter(Boolean)
          : []);
    return {
      path: String(n.path || q.path || ''),
      name: String(n.name || n.title || ''),
      cover: __absUrl(p.site, n.cover),
      summary: n.summary == null ? '' : String(n.summary),
      author: n.author == null ? '' : String(n.author),
      artist: n.artist == null ? '' : String(n.artist),
      status: n.status == null ? '' : String(n.status),
      genres: genres,
      totalPages: typeof n.totalPages === 'number' ? n.totalPages : null,
      chapters: __normChapters(n.chapters)
    };
  };

  globalThis.__novelPage = async function (q) {
    q = q || {};
    var p = __getPlugin();
    if (typeof p.parsePage !== 'function') return { chapters: [], latestChapter: null };
    var res = await p.parsePage(String(q.path || ''), String(q.page || '1'));
    return {
      chapters: __normChapters(res && res.chapters),
      latestChapter: res && res.latestChapter ? __normChapters([res.latestChapter])[0] : null
    };
  };

  globalThis.__novelChapter = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var html = await p.parseChapter(String(q.path || ''));
    return { html: html == null ? '' : String(html) };
  };

  globalThis.__novelResolveUrl = async function (q) {
    q = q || {};
    var p = __getPlugin();
    var path = String(q.path || '');
    if (typeof p.resolveUrl === 'function') {
      return { url: __absUrl(p.site, await p.resolveUrl(path, q.isNovel !== false)) };
    }
    return { url: __absUrl(p.site, path) };
  };
})();
