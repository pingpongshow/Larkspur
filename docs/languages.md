# Languages

Larkspur speaks English, German, French and Spanish. The source is written in English;
every text that people see is marked, and its translations live in catalogs, one per
language and per module:

    languages/<language>/<Module>.json      in the source
    /usr/share/larkspur/languages/…         on a computer, put there by image/usb/package.sh

The module is the Swift module of the file, as `#fileID` names it, with `-` written `_`
(`Files`, `LarkspurKit`, `larkspur_shell`, `larkspur_install`). The server's catalog is
`server.json`. A program looks a text up in its own module first, then in `LarkspurKit`,
and falls back to the English.

The language is the one the session gives, as gettext reads it: `LANGUAGE` first, unless
the locale is C, then `LC_ALL`, `LC_MESSAGES` and `LANG`. Settings → Language & Region
changes it for the next login; the installer changes it at once with `Language.use(_:)`.

## Marking a text

`tr` is in `LarkspurLanguage`, which `LarkspurKit` brings along.

```swift
tr("Cancel")
tr("Move “\(name)” to the Trash?")             // key "Move “{0}” to the Trash?"
tr("\(n) files", one: "\(n) file", count: n)    // with plural forms
tr("Open", context: "state")                    // key "[state] Open"
```

- **Whole sentences.** Never put a sentence together from pieces: `"In " + place`, or a
  word chosen by a condition inside a sentence, can't be said in another order. Write one
  `tr` for each whole sentence, with the values in it. They become `{0}`, `{1}`… in the
  order of the English, and a translation may move them.
- **Counts** always take the form with `one:` and `count:`, even when the English is the same
  for both (`"Do you want to quit these \(n) processes?"`): French and Spanish have a third
  form for millions.
- **A context** tells apart two meanings of one English word: `Open` a file and `Open` as a
  state, `Add` in a menu and `Add` as a key of the calculator, `Low` of a priority and of
  the UV index. Steps to undo use the context `undo` and are named as things, as they stand
  after “Undo”: “Undo {0}” becomes “{0} widerrufen”, “Annuler {0}” and “Deshacer {0}”.
- **Labels kept in files** (“mobile”, “home” on a card, the name of a color theme) stay in
  English where they are stored and are translated where they are shown.
- **Programs with the administrator's rights** (`larkspur-install`, `larkspur-disk`,
  `larkspur-update`, `larkspur-snapshots`) call `Language.use("en")` and answer in English.
  They mark their texts with `tr` all the same, and the app that shows an answer translates
  it with `Language.translate(message:module:)`, which also finds the values in it again.
- **The server** (Rust) marks its few texts with `language::tr("…")`; it has no plurals.
- **Launchers** carry their translations in the `.desktop` files: `Name[de]=`, `GenericName[de]=`,
  `Keywords[de]=`.

Text that is never shown, or is the same in every language, is left as it is. The check
below knows logs, keys, comparisons and names for programs by themselves. Otherwise say so
in a comment at the end of the line, which must contain *never shown* or *the same in
every language*:

```swift
(member, arguments) = ("Activate", [platform]) // Names on the bus, never shown.
```

or list the text in `languages/untranslated.txt` under the module's heading: names of
cities as time zones give them, names of fonts, sample sentences in other scripts.

## The catalogs

A catalog is JSON, sorted by key:

```json
{
  "Cancel": "Abbrechen",
  "Move “{0}” to the Trash?": "„{0}“ in den Papierkorb legen?",
  "[state] Open": "Geöffnet",
  "{0} files": {"one": "{0} Datei", "other": "{0} Dateien"}
}
```

Plural forms follow the Unicode CLDR: German `one` and `other`; French and Spanish `one`,
`many` and `other`. Braces that are meant as braces are doubled: `{{` and `}}`.

How the languages are written:

| | German | French | Spanish |
|---|---|---|---|
| Address | Sie | vous | tú |
| Quotation marks | „…“ | « … », with no-break spaces | «…» |
| Before ? ! : ; | nothing | a no-break space (narrow before ? ! ;) | ¿…? ¡…! |
| Ellipsis in a menu | space, then … | … | … |
| Percent | 50 % | 50 % | 50 % |

One word for one thing, in every app: German *Laufwerk*, *Partition*, *sichern*,
*Papierkorb*; French *disque*, *enregistrer*, *corbeille*, *Réglages de …*; Spanish
*disco*, *guardar*, *papelera*, *Ajustes de …*. When in doubt, search the catalogs for how
a word was said before.

## Adding a language

1. Add its code to `Language.supported` in `kit/Sources/LarkspurLanguage/Language.swift`,
   to `SUPPORTED` in `server/src/language.rs`, and to `LANGS` in `tests/languages_check.py`.
2. Give it its plural rule in `Language.pluralCategory` if it is not one of those there.
3. Copy `languages/de` to `languages/<code>` and translate every value; plural forms take
   the categories of the new language.
4. Add `Name[<code>]=` and the other keys to the `.desktop` files in `image/session/files`.
5. Add it to the list in Settings → Language & Region and to the installer's first step.
6. Run the check until it finds nothing, then look at the screens (below).

## Checking

```sh
python3 tests/languages_check.py            # fails on any problem; --verbose tells more
```

It finds text that is shown but not marked; keys missing from a catalog, and keys that no
source uses any more; placeholders that a translation lost or invented; counts without
their plural forms; the quotation marks and spaces of each language; and one English text
said two ways in two modules without a context.

On the screen: `tests/installer_test.py` goes through the installer in German, and
`tests/languages_test.py` starts the shell and several apps in German, French and Spanish
and takes pictures (`image/dev-vm/.local/shots/languages_test/`). Look at them for text
that is cut off; German is the longest.

Unit tests of the layer are in `kit/Tests/LarkspurKitTests/LanguageTests.swift`, and
those of the server's reader in `server/src/language.rs`.
