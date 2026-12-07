(function () {
  "use strict";

  var KEYWORDS = new Set((
    "if else elif for while do return break continue switch case default fallthrough " +
    "function func fn def lambda class struct enum union trait impl interface extends implements " +
    "import from export package module use mod pub private public protected internal static final abstract override " +
    "const let var val mut ref move async await yield defer go select chan map range type typedef " +
    "new delete this self super Self nil null None True False true false " +
    "try catch except finally throw raise panic error err ok " +
    "in is not and or as with where match when then end begin local " +
    "void int char float double bool boolean string str bytes byte rune usize isize i8 i16 i32 i64 u8 u16 u32 u64 f32 f64 " +
    "print println echo require ensure assert unsafe extern inline virtual operator sizeof"
  ).split(" ").filter(Boolean));

  var TYPES = new Set((
    "String Int Double Float Bool Array Dictionary Set Optional Any AnyObject Error Result " +
    "CGFloat CGPoint CGRect CGSize NSObject NSString NSArray NSDictionary URL Data Date " +
    "List Dict Tuple Vector HashMap HashSet Option Vec Box Rc Arc StringWriter " +
    "u8 u16 u32 u64 i8 i16 i32 i64 f32 f64 usize isize"
  ).split(" ").filter(Boolean));

  var HASH_LANGS = new Set((
    "py python sh bash zsh shell fish yaml yml toml rb ruby perl r makefile dockerfile ini conf nix " +
    "ex exs elixir ps1 powershell cmake"
  ).split(" ").filter(Boolean));

  var PLAIN_LANGS = new Set((
    "text txt plain plaintext output log diff patch"
  ).split(" ").filter(Boolean));

  var CSS_LANGS = new Set(["css", "scss", "less"]);

  function escapeHTML(text) {
    return text.replace(/[&<>]/g, function (c) {
      return c === "&" ? "&amp;" : c === "<" ? "&lt;" : "&gt;";
    });
  }

  function span(cls, text) {
    return '<span class="tok-' + cls + '">' + escapeHTML(text) + "</span>";
  }

  function highlight(code, lang) {
    var hashComments = HASH_LANGS.has(lang);
    var cssComments = CSS_LANGS.has(lang);
    var out = [];
    var i = 0;
    var n = code.length;

    while (i < n) {
      var c = code.charAt(i);

      // Comments
      if (hashComments && c === "#") {
        var eol = code.indexOf("\n", i);
        if (eol < 0) eol = n;
        out.push(span("com", code.slice(i, eol)));
        i = eol;
        continue;
      }
      if (!hashComments && !cssComments && c === "/" && code.charAt(i + 1) === "/") {
        var eol2 = code.indexOf("\n", i);
        if (eol2 < 0) eol2 = n;
        out.push(span("com", code.slice(i, eol2)));
        i = eol2;
        continue;
      }
      if (c === "/" && code.charAt(i + 1) === "*") {
        var close = code.indexOf("*/", i + 2);
        var end = close < 0 ? n : close + 2;
        out.push(span("com", code.slice(i, end)));
        i = end;
        continue;
      }

      // Strings
      if (c === '"' || c === "'" || c === "`") {
        var j = i + 1;
        while (j < n) {
          var d = code.charAt(j);
          if (d === "\\") { j += 2; continue; }
          if (d === c) { j += 1; break; }
          if (d === "\n" && c !== "`") break;
          j += 1;
        }
        out.push(span("str", code.slice(i, j)));
        i = j;
        continue;
      }

      // Numbers
      if (c >= "0" && c <= "9") {
        var prev = i > 0 ? code.charAt(i - 1) : "";
        if (!/[A-Za-z_$]/.test(prev)) {
          var m = /^(0x[0-9a-fA-F]+|0b[01]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)/.exec(code.slice(i));
          if (m) {
            out.push(span("num", m[0]));
            i += m[0].length;
            continue;
          }
        }
      }

      // Identifiers
      if (/[A-Za-z_$]/.test(c)) {
        var w = /^[A-Za-z_$][A-Za-z0-9_$]*/.exec(code.slice(i));
        var word = w[0];
        var after = i + word.length;
        var cls = null;
        if (KEYWORDS.has(word)) cls = "kw";
        else if (TYPES.has(word)) cls = "type";
        else if (code.charAt(after) === "(") cls = "fn";
        else if (/^[A-Z][A-Za-z0-9_]*$/.test(word)) cls = "type";
        out.push(cls ? span(cls, word) : escapeHTML(word));
        i = after;
        continue;
      }

      out.push(escapeHTML(c));
      i += 1;
    }

    return out.join("");
  }

  function languageOf(el) {
    var m = (el.className || "").match(/language-([\w+#.-]+)/i);
    return m ? m[1].toLowerCase() : "";
  }

  document.querySelectorAll('li > input[type="checkbox"]').forEach(function (input) {
    var li = input.parentElement;
    if (!li) return;
    li.classList.add("task-list-item");
    if (li.parentElement) li.parentElement.classList.add("contains-task-list");
    input.disabled = true;
  });

  document.querySelectorAll("pre > code").forEach(function (el) {
    var lang = languageOf(el);
    if (!lang || PLAIN_LANGS.has(lang)) return;
    el.innerHTML = highlight(el.textContent, lang);
  });
})();
