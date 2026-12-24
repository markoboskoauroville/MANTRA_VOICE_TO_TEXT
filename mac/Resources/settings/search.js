/* v91, FIND A SETTING (Marko, 22.12.2026: "have a search field for settings so I can find quickly the settings").
   The one list of the settings and the one filter over it: the dashboard page loads this file, the old window (FindSetting.swift)
   runs the same file in JavaScriptCore. A new setting = one line here; tests/settings_search_test.cjs fails when one is missing.
     id, label (its name), help (one line), section (its panel), words (other names for it, English and Croatian),
     tab + at = where it is on the page (the tab, the selector in it), win = where it is in the window ([tab, accessibility id];
     tab "" = the rows above the tabs).
   A setting is found when every word typed stands somewhere in its label, help, section or words. */
var SettingsSearch = (function () {
  "use strict";
  const E = "engine model transcription speech recognition who hears motor prepoznavanje assemblyai groq whisper deepgram parakeet speechmatics gemini google chirp cloudflare soniox elevenlabs";
  const T = "text mode as spoken correct style auto correct claude haiku sonnet opus model ispravak stil";
  const K = "hotkey shortcut keyboard function key start listening tipka precac";
  const V = "volume level loudness chime sound glasnoca zvuk";
  const s = (id, label, help, section, words, page, win) => ({id, label, help, section, words, tab: page ? page[0] : "", at: page ? page[1] : "", win: win || null});
  const k = x => "[data-k=" + x + "]";
  const list = [
    s("language", "Language", "English, Croatian or auto.", "Record", "en hr auto jezik hrvatski engleski", ["dictate", k("language")], ["Models", "lang-en"]),
    s("grammar", "Grammar correction", "Spelling and punctuation, before it is typed.", "While dictating", "auto correct correction gramatika ispravak pravopis", ["dictate", "#swG"], ["", "quickCorrection"]),
    s("style", "Style correction", "Clean sentences, no fillers.", "While dictating", "styling stil", ["dictate", "#swS"], ["Text", "textmode-style"]),
    s("cut", "Cut at pauses", "Each part is saved and sent while you talk.", "While dictating", "split silence parts pieces stanka pauza", ["dictate", k("cut")]),
    s("cut_seconds", "Pause, seconds", "How long a silence cuts.", "While dictating", "silence length split pauza sekunde", ["dictate", k("cut_seconds")]),
    s("engine_en", "Model for English", "Who writes down what you say in English.", "Models", E + " engleski", ["engines", k("engine_en")], ["Models", "engineOrder"]),
    s("engine_hr", "Model for Croatian", "Who writes down what you say in Croatian.", "Models", E + " hrvatski", ["engines", k("engine_hr")], ["Models", "engineOrder"]),
    s("engine_auto", "Model for Auto", "Who writes down what you say when the language is auto.", "Models", E, ["engines", k("engine_auto")]),
    s("engine_order", "Model order", "Best first or by family.", "Models", "sort stars family redoslijed", null, ["Models", "engineOrder"]),
    s("frankfurt", "Frankfurt relay", "Send the audio through the relay in Frankfurt.", "Route and model keys", "server route direct network speed fra posluzitelj ruta", ["engines", k("frankfurt")], ["Keys", "frankfurt"]),
    s("chirp_lock", "Lock to one account", "Chirp 3 uses only the picked account.", "Route and model keys", "google chirp lock account credit project next switch zakljucaj racun kredit", ["engines", k("chirp_lock")]),
    s("chirp_account", "Chirp 3 account", "The Google account Chirp 3 uses.", "Route and model keys", "google chirp account credit project picker racun projekt kredit", ["engines", k("chirp_account")]),
    s("fallback_1", "Fallback 1", "The model that goes on when yours does not answer.", "Route and model keys", "fallback backup provider no connection offline rezerva zamjena veza", ["engines", k("fallback_1")]),
    s("fallback_2", "Fallback 2", "The model that goes on when yours does not answer.", "Route and model keys", "fallback backup provider no connection offline rezerva zamjena veza", ["engines", k("fallback_2")]),
    s("fallback_3", "Fallback 3", "The model that goes on when yours does not answer.", "Route and model keys", "fallback backup provider no connection offline rezerva zamjena veza", ["engines", k("fallback_3")]),
    s("chirp_region", "Chirp 3 region", "Where Google writes it down.", "Route and model keys", "google chirp europe us eu speed fast location regija europa amerika brzina", ["engines", k("chirp_region")]),
    s("chirp_talking", "Chirp 3 while you talk", "Each sentence is sent at its pause.", "Route and model keys", "google chirp speed fast pause sentence pieces live brzina pauza recenica", ["engines", k("chirp_talking")]),
    s("key_list", "Model keys", "How many keys each model has, how many are resting.", "Route and model keys", "api key keys number kljuc kljucevi assemblyai groq deepgram speechmatics gemini google cloudflare soniox elevenlabs anthropic claude", ["engines", "#pr"]),
    s("keys", "Import keys", "The API keys of the models, from a file.", "Route and model keys", "api key assemblyai groq deepgram speechmatics gemini google cloudflare soniox elevenlabs anthropic claude kljuc kljucevi uvoz", ["engines", "[data-open=window]"], ["Keys", "importKeys"]),
    s("retest", "Re-test keys", "Try every key again, free.", "Route and model keys", "api key check kljuc provjera", null, ["Keys", "retestKeys"]),
    s("grammar_en", "Grammar correction, English", "Spelling and punctuation.", "Grammar and Style", "auto correct gramatika ispravak pravopis engleski", ["grammar", k("grammar_en")]),
    s("style_en", "Style correction, English", "Clean sentences, no fillers.", "Grammar and Style", "styling stil engleski", ["grammar", k("style_en")]),
    s("grammar_hr", "Grammar correction, Croatian", "Spelling and punctuation.", "Grammar and Style", "auto correct gramatika ispravak pravopis hrvatski", ["grammar", k("grammar_hr")]),
    s("style_hr", "Style correction, Croatian", "Clean sentences, no fillers.", "Grammar and Style", "styling stil hrvatski", ["grammar", k("style_hr")]),
    s("text_en", "After you speak, English", "What happens to the words before they are typed.", "After you speak", T + " engleski", ["text", k("text_en")], ["Text", "textmode-style"]),
    s("model_en", "Correction model, English", "The Claude that corrects English.", "After you speak", T + " engleski", ["text", k("model_en")], ["Text", "correct-off"]),
    s("text_hr", "After you speak, Croatian", "What happens to the words before they are typed.", "After you speak", T + " hrvatski", ["text", k("text_hr")], ["Text", "textmode-style"]),
    s("model_hr", "Correction model, Croatian", "The Claude that corrects Croatian.", "After you speak", T + " hrvatski", ["text", k("model_hr")], ["Text", "correct-off"]),
    s("text_auto", "After you speak, Auto", "What happens to the words before they are typed.", "After you speak", T, ["text", k("text_auto")]),
    s("model_auto", "Correction model, Auto", "The Claude that corrects when the language is auto.", "After you speak", T, ["text", k("model_auto")]),
    s("correct_hr", "Auto correct Croatian takes too", "Off: Croatian goes in as the model heard it.", "After you speak", "correction ispravak hrvatski", null, ["Text", "correctCroatian"]),
    s("style_button", "STYLE button", "The Claude behind Fix grammar and style.", "After you speak", "claude haiku sonnet opus model stil gumb", ["text", k("style_button")], ["Text", "stylebutton-opus"]),
    s("corrections", "Shared corrections", "Known mishearings fixed without a model.", "Words and names", "ttt database dictionary spelling table rjecnik ispravci", ["text", k("corrections")], ["Text", "tttCorrections"]),
    s("names", "Names to spell right", "Names written the way you write them.", "Words and names", "people spelling vocabulary imena", ["text", k("names")], ["Text", "names"]),
    s("additions", "Your additions to the instructions", "Added to auto correct and to STYLE.", "Words and names", "prompt style own rules upute dodaci dodatci", ["text", k("additions")], ["Text", "additions"]),
    s("dictionary", "Dictionary", "Words, emails and names, corrected in every dictation.", "Words and names", "spelling email vocabulary rjecnik rijeci", ["text", "[data-open=dictionary]"]),
    s("key_en", "English key", "Starts and stops a dictation in English.", "Keys and typing", K + " f1 engleski", ["settings", k("key_en")], ["Typing", "hotkeyEN"]),
    s("key_hr", "Croatian key", "Starts and stops a dictation in Croatian.", "Keys and typing", K + " f2 hrvatski", ["settings", k("key_hr")], ["Typing", "hotkeyHR"]),
    s("paste", "Paste when typing is refused", "The app comes to the front and the text is pasted.", "Keys and typing", "clipboard accessibility insert zalijepi", ["settings", k("paste")], ["Typing", "pasteFallback"]),
    s("click", "Click into the box when needed", "Only when the click lands on that same box.", "Keys and typing", "focus text box klik polje", ["settings", k("click")], ["Typing", "clickToFocus"]),
    s("suggestions", "Typing suggestions", "Option+Space takes the first.", "Keys and typing", "autocomplete words complete prijedlozi", ["settings", k("suggestions")], ["Typing", "typingSuggestions"]),
    s("suggest_model", "Suggestion model", "The local model behind the typing suggestions.", "Keys and typing", "local gemma autocomplete prijedlozi", ["settings", k("suggest_model")], ["Typing", "localModel"]),
    s("voice", "Voice activation", "Start and send with a spoken word.", "Keys and typing", "listen send hands free wake word glas aktivacija", ["settings", k("voice")], ["Typing", "voiceActivation"]),
    s("mic", "Microphone", "The microphone of the whole Mac.", "Sound", "input device audio mikrofon ulaz", ["settings", k("mic")], ["Sound", "systemAudio"]),
    s("speaker", "Speaker", "The speaker of the whole Mac.", "Sound", "output device audio zvucnik izlaz", ["settings", k("speaker")], ["Sound", "systemAudio"]),
    s("duck", "Quiet speakers while you dictate", "Back to where they were after.", "Sound", "duck mute lower music volume stisaj glazba", ["settings", k("duck")], ["Sound", "duck"]),
    s("sounds", "Start and stop sounds", "What you hear when listening starts and stops.", "Sound", "chime beep zvuk zvukovi", ["settings", k("sounds")], ["", "sounds"]),
    s("start_volume", "Start sound level", "How loud the start sound is.", "Sound", V, ["settings", k("start_volume")], ["Sound", "startLevel"]),
    s("stop_volume", "Stop sound level", "How loud the stop sound is.", "Sound", V, ["settings", k("stop_volume")], ["Sound", "stopLevel"]),
    s("benchmark", "Benchmark models", "Measure how fast and how exact each model is.", "Test", "speed accuracy stars test brzina tocnost", null, ["Test", "benchmark"]),
    s("test", "TEST mode", "Score each dictation against the reference sentence.", "Test", "accuracy stars reference sentence proba", null, ["Test", "statsTest"]),
    s("update", "Check for update", "Look for a newer version.", "App", "version upgrade nadogradnja verzija", ["settings", "[data-open=update]"]),
    s("window", "All settings", "The old window: import keys, benchmark, test mode.", "App", "postavke", ["settings", "[data-open=window]"]),
    s("quit", "Quit app", "Close Vox to Txt completely.", "App", "exit off quit izlaz ugasi", ["settings", "[data-pn-quit]"]),
    s("use_speechify", "Use Speechify", "Start Speechify and quit Vox to Txt.", "Use another voice to text", "other provider replace zamijeni diktiranje", ["settings", "[data-other-row=speechify]"])
  ];
  // one letter at a time, so a place in the plain text can be given back as a place in the text shown
  const plain = c => c.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace("\u0111", "d");
  const norm = t => Array.from(String(t || ""), plain).join("");
  const words = q => norm(q).split(/[\s,]+/).filter(Boolean);
  const hay = new Map(list.map(e => [e, norm([e.label, e.help, e.section, e.words].join(" "))]));
  /** the settings with every word of q, the best first: the label itself, the label's beginning, in the label, elsewhere */
  function find(q) {
    const w = words(q), whole = norm(q).trim();
    if (!w.length) return [];
    const rank = e => { const l = norm(e.label); return l === whole ? 0 : l.startsWith(whole) ? 1 : w.every(x => l.includes(x)) ? 2 : 3; };
    return list.filter(e => w.every(x => hay.get(e).includes(x))).map((e, i) => [rank(e), i, e]).sort((a, b) => a[0] - b[0] || a[1] - b[1]).map(x => x[2]);
  }
  /** where the words of q stand in the text t: [[from, to], ...] in UTF-16 units, joined where they overlap */
  function marks(t, q) {
    let flat = "", at = [], i = 0;
    for (const c of String(t || "")) { const p = plain(c); for (let n = 0; n < p.length; n++) at.push([i, i + c.length]); flat += p; i += c.length; }
    const hit = [];
    for (const w of words(q)) for (let f = flat.indexOf(w); f >= 0; f = flat.indexOf(w, f + w.length)) hit.push([at[f][0], at[f + w.length - 1][1]]);
    hit.sort((a, b) => a[0] - b[0]);
    const out = [];
    for (const h of hit) { const l = out[out.length - 1]; if (l && h[0] < l[1]) l[1] = Math.max(l[1], h[1]); else out.push(h); }
    return out;
  }
  return {list, find, marks, words, norm};
})();
if (typeof module !== "undefined") module.exports = SettingsSearch;
