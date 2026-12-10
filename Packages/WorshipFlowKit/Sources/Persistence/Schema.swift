// SYS-001: schema migrations. Named migrations are never edited after release (ADR-0004 decision 6).
import Foundation
import GRDB
import Domain

enum Schema {
    static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        // No eraseDatabaseOnSchemaChange, in any build configuration.

        migrator.registerMigration("v1") { db in
            try db.create(table: "library") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("sortOrder", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "presentation") { t in
                t.column("id", .text).primaryKey()
                t.column("libraryID", .text).notNull().references("library", onDelete: .cascade)
                t.column("title", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("titleFolded", .text).notNull().defaults(to: "")
                t.column("bodyFolded", .text).notNull().defaults(to: "")
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "presentation_on_libraryID", on: "presentation", columns: ["libraryID"])
            try db.create(table: "slide") { t in
                t.column("id", .text).primaryKey()
                t.column("presentationID", .text).notNull().references("presentation", onDelete: .cascade)
                t.column("sortOrder", .integer).notNull()
                t.column("primaryText", .text).notNull()
                t.column("secondaryText", .text)
                t.column("notes", .text).notNull().defaults(to: "")
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "slide_on_presentationID_sortOrder", on: "slide", columns: ["presentationID", "sortOrder"])
            try db.create(table: "playlist") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "playlistItem") { t in
                t.column("id", .text).primaryKey()
                t.column("playlistID", .text).notNull().references("playlist", onDelete: .cascade)
                t.column("presentationID", .text).notNull().references("presentation", onDelete: .cascade)
                t.column("sortOrder", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(index: "playlistItem_on_playlistID_sortOrder", on: "playlistItem", columns: ["playlistID", "sortOrder"])
            try db.create(index: "playlistItem_on_presentationID", on: "playlistItem", columns: ["presentationID"])
            try db.create(table: "appState") { t in
                t.column("key", .text).primaryKey()
                t.column("value", .text).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
        }

        // SLIDE-003: song sections and arrangements. Existing slides stay ungrouped.
        migrator.registerMigration("v2") { db in
            try db.create(table: "slideGroup") { t in
                t.column("id", .text).primaryKey()
                t.column("presentationID", .text).notNull().references("presentation", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("sortOrder", .integer).notNull()
            }
            try db.create(index: "slideGroup_on_presentationID_sortOrder", on: "slideGroup",
                          columns: ["presentationID", "sortOrder"])
            try db.create(table: "arrangement") { t in
                t.column("id", .text).primaryKey()
                t.column("presentationID", .text).notNull().references("presentation", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "arrangement_on_presentationID", on: "arrangement", columns: ["presentationID"])
            try db.create(table: "arrangementItem") { t in
                t.column("arrangementID", .text).notNull().references("arrangement", onDelete: .cascade)
                t.column("position", .integer).notNull()
                t.column("groupID", .text).notNull().references("slideGroup", onDelete: .cascade)
                t.primaryKey(["arrangementID", "position"])
            }
            try db.create(index: "arrangementItem_on_groupID", on: "arrangementItem", columns: ["groupID"])
            try db.alter(table: "slide") { t in
                t.add(column: "groupID", .text).references("slideGroup", onDelete: .setNull)
            }
            try db.create(index: "slide_on_groupID", on: "slide", columns: ["groupID"])
            try db.alter(table: "playlistItem") { t in
                t.add(column: "arrangementID", .text).references("arrangement", onDelete: .setNull)
            }
            try db.create(index: "playlistItem_on_arrangementID", on: "playlistItem", columns: ["arrangementID"])
        }

        // SYS-002: themes, Looks, props, screen profiles and media assets (KI-016).
        migrator.registerMigration("v3") { db in
            try db.create(table: "theme") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("nameFolded", .text).notNull()
                t.column("definition", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "look") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("screens", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "prop") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("imagePath", .text).notNull()
                t.column("bookmark", .blob)
                t.column("frame", .text).notNull()
                t.column("opacity", .double).notNull()
                t.column("isOn", .boolean).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "screenProfile") { t in
                t.column("id", .text).primaryKey()
                t.column("sortOrder", .integer).notNull()
                t.column("name", .text).notNull()
                t.column("role", .text).notNull()
                t.column("destination", .text).notNull()
                t.column("displayID", .integer)
                t.column("isEnabled", .boolean).notNull()
            }
            try db.create(table: "mediaAsset") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("path", .text).notNull().unique()
                t.column("bookmark", .blob)
                t.column("duration", .double)
                t.column("pixelWidth", .integer)
                t.column("pixelHeight", .integer)
                t.column("addedAt", .datetime).notNull()
            }
            try db.create(index: "mediaAsset_on_kind", on: "mediaAsset", columns: ["kind"])
            // No foreign key: the value may be a built-in theme id, which has no row. deleteTheme clears it.
            try db.alter(table: "presentation") { t in
                t.add(column: "themeID", .text)
            }
            try db.create(index: "presentation_on_themeID", on: "presentation", columns: ["themeID"])
        }

        // STAGE-001a: stage layouts and timers. Definitions are JSON text (see `SettingsJSON`).
        migrator.registerMigration("v4") { db in
            try db.create(table: "stageLayout") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("definition", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "showTimer") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("definition", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
        }

        // SLIDE-001a: objects on a slide (text boxes, shapes, images) as JSON text; NULL when a slide has none.
        migrator.registerMigration("v5") { db in
            try db.alter(table: "slide") { t in
                t.add(column: "objects", .text)
            }
        }

        // HW-002 / OUT-005: SDI destinations, mirrors and the SDI video mode. One JSON column holds everything a plain
        // display or window profile does not need; it stays NULL for them, so rows written by v5 read unchanged.
        migrator.registerMigration("v6") { db in
            try db.alter(table: "screenProfile") { t in
                t.add(column: "extra", .text)
            }
        }

        // LIB-004b: Bible translations imported into the library (ADR-0008) and their verses. The full-text index over the
        // folded verse text is derived data, created at open when FTS5 exists (see `ScriptureIndex`), not here.
        migrator.registerMigration("v7") { db in
            try db.create(table: "scriptureTranslation") { t in
                t.column("id", .text).primaryKey()
                // The translation file's id ("kjv", "VI1925"). Unique ignoring case.
                t.column("code", .text).notNull().unique().collate(.nocase)
                t.column("name", .text).notNull()
                t.column("language", .text).notNull()
                t.column("abbreviation", .text).notNull()
                t.column("copyright", .text)
                t.column("licence", .text)
                t.column("sourceDescription", .text)
                t.column("isPublicDomain", .boolean).notNull()
                t.column("ownerApprovalJSON", .text)
                t.column("versificationID", .text).notNull()
                t.column("versificationJSON", .text)
                t.column("versificationNote", .text)
                t.column("verseCount", .integer).notNull()
                t.column("importedAt", .datetime).notNull()
            }
            try db.create(table: "scriptureVerse", options: [.withoutRowID]) { t in
                t.column("translationID", .text).notNull().references("scriptureTranslation", onDelete: .cascade)
                t.column("bookOrder", .integer).notNull()
                t.column("chapter", .integer).notNull()
                t.column("verse", .integer).notNull()
                t.column("text", .text).notNull()
                t.column("textFolded", .text).notNull()
                t.primaryKey(["translationID", "bookOrder", "chapter", "verse"])
            }
        }
        // UI-002: a playlist item is a presentation, a section header or a countdown. `kind` and `payload` (small JSON) say which;
        // `presentationID` becomes nullable, which SQLite only allows by rebuilding the table. Existing rows become presentation items.
        migrator.registerMigration("v8") { db in
            try db.create(table: "playlistItem_v8") { t in
                t.column("id", .text).primaryKey()
                t.column("playlistID", .text).notNull().references("playlist", onDelete: .cascade)
                t.column("presentationID", .text).references("presentation", onDelete: .cascade)
                t.column("sortOrder", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("arrangementID", .text).references("arrangement", onDelete: .setNull)
                t.column("kind", .text).notNull().defaults(to: "presentation")
                t.column("payload", .text)
            }
            try db.execute(sql: """
                INSERT INTO playlistItem_v8 (id, playlistID, presentationID, sortOrder, createdAt, arrangementID, kind, payload)
                SELECT id, playlistID, presentationID, sortOrder, createdAt, arrangementID, 'presentation', NULL FROM playlistItem
                """)
            try db.drop(table: "playlistItem")
            try db.rename(table: "playlistItem_v8", to: "playlistItem")
            try db.create(index: "playlistItem_on_playlistID_sortOrder", on: "playlistItem", columns: ["playlistID", "sortOrder"])
            try db.create(index: "playlistItem_on_presentationID", on: "playlistItem", columns: ["presentationID"])
            try db.create(index: "playlistItem_on_arrangementID", on: "playlistItem", columns: ["arrangementID"])
        }

        // CUE-002a: macros, slide actions, scheduled events, the schedule engine's state and MIDI bindings. Each definition is JSON
        // text with its own `version` (see `CueEngine`). A slide's actions are deleted with the slide; a reflow re-attaches them to the
        // slides whose words did not change (see `LibraryStore.replaceContent`). Rows of the other tables are untouched.
        migrator.registerMigration("v9") { db in
            try db.create(table: "cueMacro") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("definition", .text).notNull()
                t.column("sortOrder", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "cueMacro_on_sortOrder", on: "cueMacro", columns: ["sortOrder"])
            try db.create(table: "cueSlideActions") { t in
                t.column("slideID", .text).primaryKey().references("slide", onDelete: .cascade)
                t.column("definition", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "cueScheduledEvent") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("enabled", .boolean).notNull()
                t.column("definition", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            // One row, enforced: the engine's fired-occurrence state and the latest check are written together.
            try db.create(table: "cueScheduleState") { t in
                t.column("id", .integer).primaryKey().check { $0 == 1 }
                t.column("state", .text).notNull()
                t.column("lastCheckedAt", .datetime)
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "cueMIDIBinding") { t in
                t.column("id", .text).primaryKey()
                t.column("definition", .text).notNull()
                t.column("sortOrder", .integer).notNull()
            }
            try db.create(index: "cueMIDIBinding_on_sortOrder", on: "cueMIDIBinding", columns: ["sortOrder"])
        }

        // CUE-002b: the paired devices of the remote control server. A salted hash of each token, never the token. Rows of the
        // other tables are untouched.
        migrator.registerMigration("v10") { db in
            try db.create(table: "remoteToken") { t in
                t.column("id", .text).primaryKey()
                t.column("label", .text).notNull()
                t.column("salt", .blob).notNull()
                t.column("hash", .blob).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("lastUsed", .datetime)
            }
        }

        // FIX-G (MEDIA-010, KI-100): a slide's own background is stored with the slide, as JSON text of a `MediaSelection`, NULL
        // when it has none. Additive. The entries the media slice kept in `appState` ("slideBackgrounds.<presentation id>", a
        // JSON object from slide id to selection) are moved into the slide rows and removed; an entry for a slide or a
        // presentation that no longer exists, or one that cannot be read, is dropped. Nothing else is touched. A column (not a
        // child table): one background per slide, so the slide's own row carries it, and it goes with the row on delete.
        migrator.registerMigration("v11") { db in
            try db.alter(table: "slide") { t in t.add(column: "background", .text) }
            let prefix = "slideBackgrounds."
            let rows = try Row.fetchAll(db, sql: "SELECT key, value FROM appState WHERE substr(key, 1, ?) = ?",
                                        arguments: [prefix.count, prefix])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            for row in rows {
                let key: String = row["key"]
                let value: String = row["value"]
                if let presentation = UUID(uuidString: String(key.dropFirst(prefix.count))),
                   let data = value.data(using: .utf8),
                   let stored = try? JSONDecoder().decode([String: MediaSelection].self, from: data) {
                    for (slideText, selection) in stored {
                        guard let slide = UUID(uuidString: slideText) else { continue }
                        let text = String(decoding: try encoder.encode(selection), as: UTF8.self)
                        try db.execute(sql: "UPDATE slide SET background = ? WHERE id = ? AND presentationID = ?",
                                       arguments: [text, slide.uuidString, presentation.uuidString])
                    }
                }
                try db.execute(sql: "DELETE FROM appState WHERE key = ?", arguments: [key])
            }
        }

        // UI-005b: additive. A library has a kind (existing libraries are songs); a playlist may carry a service date and time; a prop
        // has the roles it may appear on (existing props keep audience and broadcast, where they were drawn; the stage never drew them), a kind (existing
        // props are pictures) and, for a text prop, its words and look as JSON. Nothing is rewritten or removed.
        migrator.registerMigration("v12") { db in
            try db.alter(table: "library") { t in t.add(column: "kind", .text).notNull().defaults(to: "songs") }
            try db.alter(table: "playlist") { t in t.add(column: "serviceAt", .datetime) }
            try db.alter(table: "prop") { t in
                t.add(column: "targets", .text).notNull().defaults(to: #"["audience","broadcast"]"#)
                t.add(column: "kind", .text).notNull().defaults(to: "image")
                t.add(column: "text", .text)
            }
        }

        // UI-005h: additive. The built-in themes now draw the design's looks, so a library that already has content gets the two earlier looks
        // as ordinary themes ("Classic full screen", "Classic lower third") the church can pick again, rename, edit or delete. Nothing that is
        // stored is rewritten: the new theme and text-style fields are optional in the stored JSON and an absent one means the earlier look, so
        // every theme a church made keeps drawing exactly what it drew. A library with no presentation and no theme has nothing to go back to
        // and gets none. The definitions are frozen here as literals (not read from the code's current built-ins), and the fixed ids make
        // the insert idempotent.
        migrator.registerMigration("v13") { db in
            let hasContent = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM presentation) OR EXISTS(SELECT 1 FROM theme)") ?? false
            guard hasContent else { return }
            let now = Date()
            for theme in ClassicThemesV13.themes {
                try db.execute(sql: """
                    INSERT OR IGNORE INTO theme (id, name, nameFolded, definition, createdAt, updatedAt) VALUES (?, ?, ?, ?, ?, ?)
                    """, arguments: [theme.id.dbText, theme.name, SearchFolding.fold(theme.name), try SettingsJSON.encode(theme), now, now])
            }
        }

        // FIX-K (SLIDE): additive. A slide's own text frames (a moved or resized lyric box, in the theme's coordinate space) are stored with the slide as JSON text
        // of a `SlideTextFrames`, NULL when it has none. Nothing is rewritten: every slide keeps drawing the theme's frames until its own are set.
        migrator.registerMigration("v14") { db in
            try db.alter(table: "slide") { t in t.add(column: "textFrames", .text) }
        }

        // SYS-015: additive, for the mode features. A media item may carry a mark in and a mark out (seconds; NULL is the whole clip), and may carry markers:
        // named times in the clip, each with the actions that run when playback passes it (`actions` is the versioned JSON the cue rows use,
        // `{"version":1,"actions":[...]}`). One table serves the Media bin's markers and the Cues' playback markers. A marker goes with its media item.
        // Nothing is rewritten. Written against literal names, not against any Swift type, so later changes to those types cannot change this step.
        // The other stored fields of the same slice live inside JSON that is already stored (slide objects, screen profiles) and need no column.
        migrator.registerMigration("v15") { db in
            try db.alter(table: "mediaAsset") { t in
                t.add(column: "markIn", .double)
                t.add(column: "markOut", .double)
            }
            try db.create(table: "mediaMarker") { t in
                t.column("id", .text).primaryKey()
                t.column("assetID", .text).notNull().references("mediaAsset", onDelete: .cascade)
                t.column("time", .double).notNull()
                t.column("name", .text)
                t.column("actions", .text).notNull()
                t.column("sortOrder", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "mediaMarker_on_assetID", on: "mediaMarker", columns: ["assetID"])
        }

        // MEDIA-004a (ADR-0010 decision 5): changes no table and no column. A media item may now be of kind `live` (a network video source; its `path` holds the
        // source's name), which a build that does not know the kind cannot decode. The step exists so that such a build refuses the library through the
        // newer-library guard, as it does for v15 (ADR-0009 decision 2). A one-way step: rolling back needs the copy taken before it (ADR-0009 decision 4).
        migrator.registerMigration("v16") { _ in }

        return migrator
    }
}

/// The two built-in looks as they were before UI-005h, written out so that migration v13 never depends on what the code draws today.
private enum ClassicThemesV13 {
    private static let gold = ColorRGBA(red: 1, green: 0.86, blue: 0.4)

    static let themes: [Theme] = [
        Theme(id: Theme.classicFullScreenID, name: "Classic full screen", background: .media,
              primary: TextBlock(style: TextStyle(fontName: "Helvetica Neue", fontSize: 84, color: .white, outlineWidth: 4, outlineColor: .black),
                                 frame: NormalizedRect(x: 0.06, y: 0.18, width: 0.88, height: 0.32), alignment: .center, verticalAlignment: .bottom),
              secondary: TextBlock(style: TextStyle(fontName: "Helvetica Neue", fontSize: 64, color: gold, outlineWidth: 3, outlineColor: .black),
                                   frame: NormalizedRect(x: 0.06, y: 0.52, width: 0.88, height: 0.28), alignment: .center, verticalAlignment: .top)),
        Theme(id: Theme.classicLowerThirdID, name: "Classic lower third", background: .transparent,
              primary: TextBlock(style: TextStyle(fontName: "Helvetica Neue", fontSize: 60, color: .white, outlineWidth: 3, outlineColor: .black),
                                 frame: NormalizedRect(x: 0.08, y: 0.70, width: 0.84, height: 0.14), alignment: .center, verticalAlignment: .bottom),
              secondary: TextBlock(style: TextStyle(fontName: "Helvetica Neue", fontSize: 44, color: gold, outlineWidth: 2, outlineColor: .black),
                                   frame: NormalizedRect(x: 0.08, y: 0.85, width: 0.84, height: 0.11), alignment: .center, verticalAlignment: .top)),
    ]
}
