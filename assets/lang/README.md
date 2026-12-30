# Languages

Every file here is a language of the app's interface. To add one:

1. Copy `en.json` to `<code>.json`: the language's code (`fr.json`, `de.json`), with the country after
   an underscore when it matters (`pt_BR.json`).
2. Translate what is on the right of each line. Leave the left side alone: the app looks texts up by it.

```json
{
  "@language": "Français",
  "Home": "Accueil",
  "Added to {name}": "Ajouté à {name}",
  "{n} episodes": {"one": "{n} épisode", "other": "{n} épisodes"}
}
```

That is all: the app finds the file by itself and lists it in Settings > Appearance > Language, by the
name in `@language`. A device already in that language gets it on its own.

- `{name}` stands for something the app fills in. Keep it, anywhere in the sentence.
- A text with a count has forms. Write the ones your language uses: `zero`, `one`, `two`, `few`,
  `many`, `other` (`other` is always needed; Arabic uses all six).
- A line left out, or left empty, shows in English.
- Languages written from right to left (Arabic, Hebrew, Persian, Urdu...) mirror the layout by
  themselves. `"@direction": "rtl"` does it for one the app doesn't know.
- Save the file as UTF-8. If a comma or a quote is missing, the app can't read the file and stays as it is.

After the app's own texts change, `dart run tool/lang/update.dart` rewrites `en.json` and adds the new
lines, empty, to the other files (`--check` only says what is missing). In code, a text is written
`tr('Added to {name}', {'name': x})`, or `trn(n, '{n} episode', '{n} episodes')` for a count.
