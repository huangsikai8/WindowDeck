import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Exercises the logic that has no other way of being checked.
///
/// There is no test target: the app is a single SwiftPM executable, and the
/// pieces worth testing need `AppStore`, which is `@MainActor` and reads the
/// state file. Running in-process against a throwaway state directory gets the
/// coverage without either problem.
///
/// Run with `WINDOWDECK_SELFTEST=1`, which also sets a temporary state directory
/// in `build.sh`. It must never run against the real state file.
@MainActor
enum SelfTest {

    private static var failures: [String] = []
    private static var passes = 0

    static var isRequested: Bool {
        ProcessInfo.processInfo.environment["WINDOWDECK_SELFTEST"] == "1"
    }

    /// A store with Main and two named capsules, from an empty state file.
    ///
    /// Cases used to inherit whatever the previous one saved — every `AppStore()`
    /// reads the same file — and that leaked twice in ways that made a case
    /// silently measure something other than what it claimed. Starting each case
    /// from nothing costs one file delete and removes the whole class of bug.
    /// Safe because `run()` refuses to start without `WINDOWDECK_STATE_DIR`.
    private static func freshStore(_ names: [String] = ["Work", "Study"]) -> AppStore {
        try? FileManager.default.removeItem(at: StateStore.fileURL)
        try? FileManager.default.removeItem(at: StateStore.backupURL)
        // Seeded with this boot's time, which is what a live session's file
        // always carries. Restore only trusts a saved window id when the file
        // was written during the same boot — ids mean nothing across one — so a
        // store built from *nothing* cannot exercise id matching at all.
        var seed = PersistedState()
        seed.bootTime = AppStore.systemBootTime
        StateStore.save(seed)
        let store = AppStore()
        for name in names { store.addGroup(named: name) }
        return store
    }

    /// What one capsule draws. The strip is a row of these now, so a case that
    /// used to ask for "the items on screen" names the capsule it means.
    private static func items(_ store: AppStore, in groupID: UUID) -> [DeckItem] {
        store.sections(includingCollapsed: true).first { $0.groupID == groupID }?.items ?? []
    }

    private static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passes += 1
        } else {
            failures.append("FAIL  \(name)\(detail().isEmpty ? "" : "  — \(detail())")")
        }
    }

    static func run() -> Never {
        precondition(ProcessInfo.processInfo.environment["WINDOWDECK_STATE_DIR"] != nil,
                     "self-test refuses to run against the real state file")

        persistence()
        ordering()
        newWindowSitsBesideItsApp()
        matching()
        membership()
        sections()
        layout()
        sectionsWithWindows()
        clustering()
        clusterSurvivesClosing()
        clusterHoldsOneSlot()
        clusterSlotSurvivesRelaunch()
        clusterAdoptsItsSlot()
        clusterStandsWhereItsLeadDoes()
        handFiledWindowKeepsItsPlace()
        edgeCases()
        runningState()
        closedWindowLauncher()
        launcherIsUniqueAndStaysPut()
        launcherRegressions()
        launcherWithNoSlotBehindIt()
        launcherKeepsItsWindowsPlace()
        orderDiffNamesWhatMoved()
        launcherNeverStandsBesideALiveWindow()
        pinnedAppKeepsItsWindowsPlace()
        appReturnsToItsCapsuleAfterAReboot()
        anAppSpreadAcrossCapsulesHasNoHome()
        anOrphanedAppHomeIsPurged()
        aCapsuleLosesItsClaimWhenTheWindowLeaves()
        dragLandsOnAnUnrankedNeighbour()
        anAppsIconNeverMovesAcrossACloseCycle()
        stackRemembersItsArrangement()
        cyclingAgreesWithTheHoverList()
        cycleOrderCanBeOverriddenPerCall()
        windowCycleActionStorageKeysAreDistinct()
        bothAppCyclersBindSimultaneously()
        launcherArrivesWithoutAGap()
        activeCapsuleTracking()
        activationRaiseIsNotIntent()
        iconInkStaysInsideItsTile()
        clusterIconsFillTheirTile()
        newWindowPlacement()
        twoInstancesOfOneApp()
        menuIconCaching()
        capturing()
        aDeadSlotNeverClaimsANewWindow()
        aMultiWindowTileDragsBetweenCapsules()
        aStillPointerDoesNotHover()
        reorderingInsideAFoldedGroup()
        allGroupsRowOrdering()
        pruning()
        restoring()
        cyclingByRecency()
        cyclingByStripOrder()
        cyclingStartIndex()
        cyclingAppScope()
        sweepOrderIsTotal()
        windowsElsewhereSurviveTheSweep()
        cyclingAcrossTwoGroups()
        cyclingScopedToCapsule()
        cyclingPersistence()
        switcherStylePersistence()
        appStacks()
        appStackOpensItsOwnWindows()
        appStackOrdering()
        appStackOrderSurvivesRelaunch()
        orderSurvivesAStaggeredRestore()
        arrangementDoesNotDriftAcrossRelaunches()
        savedOrderKeepsDistinctSameTitledWindows()
        loneStackedWindowKeepsTheStacksSlot()
        appStackInteractions()
        appStackPersistence()
        appStackHover()
        appStackTitleOnly()
        chipPeeksWithoutAThumbnail()
        peekSitsExactlyOnItsWindow()
        switchEntries()
        menuModelIsSharedAcrossACapsule()
        restorePassIsQuietWhenNothingChanged()
        staleDescriptionsArePrunedWithoutClusters()
        windowCountMatchesTheDrawnRow()
        deckSizing()
        deckSizePersistence()
        tracing()

        print("\n=== self-test: \(passes) passed, \(failures.count) failed ===")
        for line in failures { print(line) }
        exit(failures.isEmpty ? 0 : 1)
    }

    // MARK: - Persistence

    private static func persistence() {
        // A file written before a field existed must still load.
        let legacy = """
        {"groups":[{"id":"A","name":"Old","colorIndex":1,"members":[{"bundleID":"x","title":"t"}]}]}
        """
        let decoded = try? JSONDecoder().decode(PersistedState.self, from: Data(legacy.utf8))
        check("legacy file decodes", decoded != nil)
        check("legacy group survives", decoded?.groups.first?.name == "Old")
        check("legacy member survives", decoded?.groups.first?.members.count == 1)
        check("absent field takes its default", decoded?.showRunningApps == true)

        // A field whose *type* changed must degrade to its default, not fail the
        // file — this is the shape that once wiped every group.
        let wrongType = """
        {"groups":[{"id":"A","name":"Keep","colorIndex":1,"members":[]}],"showTitles":"yes","swipeSensitivity":[1,2]}
        """
        let salvaged = try? JSONDecoder().decode(PersistedState.self, from: Data(wrongType.utf8))
        check("changed field type does not fail the file", salvaged != nil)
        check("groups survive a bad sibling field", salvaged?.groups.first?.name == "Keep")
        check("bad field falls back to default", salvaged?.showTitles == true)

        // Round trip.
        var state = PersistedState()
        state.groups = [PersistedGroup(id: "G", name: "Round", colorIndex: 2,
                                       customColorHex: "FF8800",
                                       members: [MemberRef(bundleID: "b", title: "t", windowID: 42)])]
        let data = try? JSONEncoder().encode(state)
        let back = data.flatMap { try? JSONDecoder().decode(PersistedState.self, from: $0) }
        check("round trip keeps custom colour", back?.groups.first?.customColorHex == "FF8800")
        check("round trip keeps window id", back?.groups.first?.members.first?.windowID == 42)

        check("hex parses", Color(hex: "FF8800") != nil)
        check("bad hex is rejected", Color(hex: "nope") == nil)

        migration()
    }

    /// Bringing an old file up to the one-capsule-per-window model.
    ///
    /// Every one of these is a way a user's groups could quietly be lost or
    /// duplicated on the first launch after the change, which is the most
    /// expensive thing this app can do.
    private static func migration() {
        // A file from before Main existed: the retired All group's arrangement,
        // launchers and clusters lived outside `groups`, and a window could be
        // filed in several groups at once.
        let old = """
        {"groups":[
          {"id":"M","name":"Main","colorIndex":1,"members":[
             {"bundleID":"com.a","title":"one"},{"bundleID":"com.b","title":"two"}]},
          {"id":"W","name":"Work","colorIndex":2,"members":[{"bundleID":"com.b","title":"two"}]}],
         "allGroupPinnedBundleIDs":["com.apple.finder"],
         "allGroupStackedBundleIDs":["com.google.Chrome"],
         "activeGroupID":"00000000-0000-0000-0000-0000574E4441",
         "pillView":true}
        """
        let migrated = try? JSONDecoder().decode(PersistedState.self, from: Data(old.utf8))
        check("an old file still decodes", migrated != nil)
        check("exactly one group is Main",
              migrated?.groups.filter(\.isMain).count == 1)
        check("the group already called Main is the one adopted",
              migrated?.groups.first?.name == "Main" && migrated?.groups.first?.isMain == true)
        check("Main sorts first", migrated?.groups.first?.isMain == true)

        // The catch-all must lose ties, or every specific capsule empties into it.
        let work = migrated?.groups.first { $0.name == "Work" }
        check("a window filed in both stays with the specific group",
              work?.members.count == 1 && work?.members.first?.title == "two")
        // Main's own list is left alone — it is inert, and the first save drops
        // it. Deleting it during migration would throw away the membership of a
        // group adopted *as* Main because the file named none.
        check("the adopted group keeps its members on disk",
              migrated?.groups.first?.members.count == 2)

        // All's leftovers belong to Main now — losing them would lose every pin.
        check("All's launchers move to Main",
              migrated?.groups.first?.pinnedAppBundleIDs == ["com.apple.finder"])
        check("All's stacks move to Main",
              migrated?.groups.first?.stackedAppBundleIDs == ["com.google.Chrome"])

        // A file with no group called Main at all: the first one is adopted
        // rather than a second Main being invented beside it.
        let noMain = """
        {"groups":[{"id":"A","name":"Alpha","colorIndex":1,"members":[]},
                   {"id":"B","name":"Beta","colorIndex":2,"members":[]}]}
        """
        let adopted = try? JSONDecoder().decode(PersistedState.self, from: Data(noMain.utf8))
        check("a file with no Main adopts its first group",
              adopted?.groups.first?.name == "Alpha" && adopted?.groups.first?.isMain == true)
        check("no extra group is invented", adopted?.groups.count == 2)

        // And an empty file still ends up with somewhere to draw windows.
        let empty = try? JSONDecoder().decode(PersistedState.self, from: Data("{\"groups\":[]}".utf8))
        check("an empty file still yields a Main",
              empty?.groups.count == 1 && empty?.groups.first?.isMain == true)
    }

    // MARK: - Ordering

    private static func ordering() {
        let store = freshStore()
        let group = store.groups.first { !$0.isMain }
        guard let group else { return check("a group exists to order", false) }

        store.setOrder(["w1", "w2", "w3", "w4"], in: group.id)

        // The bug that made the last position unreachable.
        store.moveItem("w1", before: "w4", in: group.id)
        check("drag to the far right lands last",
              store.order(in: group.id) == ["w2", "w3", "w4", "w1"],
              "\(store.order(in: group.id))")

        store.moveItem("w1", before: "w2", in: group.id)
        check("drag leftward lands before the target",
              store.order(in: group.id) == ["w1", "w2", "w3", "w4"],
              "\(store.order(in: group.id))")

        store.moveItem("w3", before: "w2", in: group.id)
        check("short leftward move",
              store.order(in: group.id) == ["w1", "w3", "w2", "w4"],
              "\(store.order(in: group.id))")
    }

    /// Where a newly opened window is drawn inside a capsule that already has an
    /// arrangement.
    ///
    /// Nothing mints an order key for a new window — `captureNewWindows` files it
    /// into membership and stops — so it is unranked, and an unranked item used
    /// to be sent to the end of the row. That put a second Finder window at the
    /// far right of the capsule while the first sat wherever the arrangement had
    /// it, and the app's windows scattered as more opened.
    ///
    /// It hides on a fresh install, which is why it lasted: with an *empty* order
    /// the default sort already groups by application, and the arrangement is
    /// only non-empty once the restore pass has rebuilt it from `savedOrder` —
    /// every session after the first.
    private static func newWindowSitsBesideItsApp() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let finder = WindowInfo.testInstance(id: 900, bundleID: "com.finder",
                                             title: "Documents", pid: 1)
        let browser = WindowInfo.testInstance(id: 901, bundleID: "com.browser",
                                              title: "Docs", pid: 2)
        let mail = WindowInfo.testInstance(id: 902, bundleID: "com.mail",
                                           title: "Inbox", pid: 3)
        var live = [finder, browser, mail]
        store.windows = live
        store.noteWindowRefs(live)
        for id in [900, 901, 902] { store.add(CGWindowID(id), to: group) }
        store.setOrder(["w900", "w901", "w902"], in: group)
        check("the arrangement is what it was set to",
              items(store, in: group).map(\.orderKey) == ["w900", "w901", "w902"],
              "\(items(store, in: group).map(\.orderKey))")

        /// Makes a window a member of the capsule while leaving the arrangement
        /// silent about it — which is the only state this rule speaks for.
        ///
        /// It takes two steps because every path a window can *arrive* by now
        /// gives it a slot: `flushPendingCaptures` for one that opened here,
        /// `add` for one filed by hand. What is left unranked is a window the
        /// capsule is merely drawing — one that was open before the arrangement
        /// existed, or that auto-capture never claimed.
        func fileUnranked(_ id: CGWindowID) {
            let before = store.order(in: group)
            store.add(id, to: group)
            store.setOrder(before, in: group)
        }

        // A second Finder window. Nothing has given it a key.
        let second = WindowInfo.testInstance(id: 903, bundleID: "com.finder",
                                             title: "Downloads", pid: 1)
        live.append(second)
        store.windows = live
        store.noteWindowRefs(live)
        store.add(903, to: group)
        check("filing a window by hand writes it a slot beside its own app's",
              store.order(in: group) == ["w900", "w903", "w901", "w902"],
              "\(store.order(in: group))")

        store.setOrder(["w900", "w901", "w902"], in: group)
        check("a new window is drawn beside its own app's",
              items(store, in: group).map(\.orderKey) == ["w900", "w903", "w901", "w902"],
              "\(items(store, in: group).map(\.orderKey))")
        check("and an unranked window writes nothing to the arrangement",
              store.order(in: group) == ["w900", "w901", "w902"],
              "\(store.order(in: group))")

        // A third queues behind the second rather than landing on the same
        // anchor, which is why the search runs over the growing list.
        let third = WindowInfo.testInstance(id: 904, bundleID: "com.finder",
                                            title: "Desktop", pid: 1)
        live.append(third)
        store.windows = live
        store.noteWindowRefs(live)
        fileUnranked(904)
        check("several new windows of one app keep their order",
              items(store, in: group).map(\.orderKey) == ["w900", "w903", "w904", "w901", "w902"],
              "\(items(store, in: group).map(\.orderKey))")

        // An app with nothing in this capsule has no anchor, and still trails.
        let stranger = WindowInfo.testInstance(id: 905, bundleID: "com.notes",
                                               title: "Notes", pid: 4)
        live.append(stranger)
        store.windows = live
        store.noteWindowRefs(live)
        fileUnranked(905)
        check("a window with no sibling here still trails",
              items(store, in: group).map(\.orderKey).last == "w905",
              "\(items(store, in: group).map(\.orderKey))")

        // Dropping it somewhere lands it there: a drag names a position, and the
        // affinity only ever speaks for an item the user has not placed. Note
        // what happens to `w904`, which is still unplaced — it follows its
        // sibling to the new position rather than staying beside `w900`,
        // because the anchor is the *last* window of the app on the row. That
        // is the rule working, not a leak: an unarranged window has no position
        // of its own to keep.
        store.moveItem("w903", before: "w902", in: group)
        check("dragging a newly placed window puts it where it was dropped",
              items(store, in: group).map(\.orderKey)
                  == ["w900", "w901", "w903", "w904", "w902", "w905"],
              "\(items(store, in: group).map(\.orderKey))")

        // And an arrangement the user made outranks the affinity outright: two
        // windows of one app deliberately dragged apart stay apart, since both
        // are ranked and neither is the affinity's business.
        store.windows = [finder, browser, mail, second]
        store.setOrder(["w900", "w901", "w902", "w903"], in: group)
        check("windows deliberately arranged apart are not pulled together",
              items(store, in: group).map(\.orderKey) == ["w900", "w901", "w902", "w903"],
              "\(items(store, in: group).map(\.orderKey))")
    }

    // MARK: - Restore matching

    private static func matching() {
        let exact = MemberRef(bundleID: "com.x", title: "Report.docx", windowID: 7)
        let window = WindowInfo.testInstance(id: 99, bundleID: "com.x", title: "Report.docx")
        check("exact title matches", exact.matches(window))

        let renamed = WindowInfo.testInstance(id: 99, bundleID: "com.x", title: "Merging: Report.docx")
        check("exact match rejects a changed title", !exact.matches(renamed))
        check("loose match survives a prefix", exact.looselyMatches(renamed))

        let otherApp = WindowInfo.testInstance(id: 99, bundleID: "com.y", title: "Report.docx")
        check("loose match never crosses apps", !exact.looselyMatches(otherApp))

        let short = MemberRef(bundleID: "com.x", title: "Inbox", windowID: 1)
        let alsoShort = WindowInfo.testInstance(id: 2, bundleID: "com.x", title: "Inbox — Work")
        check("loose match ignores short titles", !short.looselyMatches(alsoShort))
    }

    // MARK: - Membership

    private static func membership() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let main = store.main.id
        let a = store.groups[1].id, b = store.groups[2].id

        // A window nothing claims is in Main, with nothing written down.
        check("an unclaimed window is in Main", store.isMember(5, of: main))
        check("Main holds no membership list", store.main.memberIDs.isEmpty)

        store.add(5, to: a)
        check("added to a group", store.isMember(5, of: a))
        check("and it left Main", !store.isMember(5, of: main))

        store.moveItem("w5", from: a, to: b)
        check("move joins the target", store.isMember(5, of: b))
        check("move leaves the source", !store.isMember(5, of: a))

        // The invariant the whole model rests on: one capsule, never two.
        check("a window is in exactly one capsule",
              store.groups.filter { $0.memberIDs.contains(5) }.count == 1)

        // Dropping into Main is how a window leaves a group.
        store.moveItem("w5", from: b, to: main)
        check("dropping into Main clears the old membership", !store.isMember(5, of: b))
        check("and Main draws it again", store.isMember(5, of: main))
        check("without writing a member id", store.main.memberIDs.isEmpty)

        store.pinApp(bundleID: "com.apple.finder", in: a)
        check("pinned to a group", store.pinnedApps(in: a).contains { $0.bundleID == "com.apple.finder" })
        store.moveItem("pcom.apple.finder", from: a, to: b)
        check("pin moves to the target", store.pinnedApps(in: b).contains { $0.bundleID == "com.apple.finder" })
        check("pin leaves the source", !store.pinnedApps(in: a).contains { $0.bundleID == "com.apple.finder" })
    }

    // MARK: - Sections

    private static func sections() {
        let store = freshStore()
        // With no windows at all there is nothing to draw — an empty capsule is
        // omitted rather than left as a bare outline.
        check("empty groups are omitted", store.sections.isEmpty, "\(store.sections.count)")

        let window = WindowInfo.testInstance(id: 1, bundleID: "com.a", title: "One")
        store.windows = [window]
        check("an unclaimed window puts Main on the strip",
              store.sections.count == 1 && store.sections.first?.groupID == store.main.id)
        check("every section is a capsule", store.sections.allSatisfy(\.isPill))
    }

    // MARK: - Sections with real windows

    private static func sectionsWithWindows() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let main = store.main.id
        let a = store.groups[1].id, b = store.groups[2].id

        // A real bundle id: `pinApp` resolves the application on disk and does
        // nothing for one that does not exist, which would make the pin check
        // below pass vacuously.
        let inWork = WindowInfo.testInstance(id: 10, bundleID: "com.apple.finder", title: "Filed")
        let alsoWork = WindowInfo.testInstance(id: 11, bundleID: "com.y", title: "AlsoFiled")
        let loose = WindowInfo.testInstance(id: 12, bundleID: "com.z", title: "Loose")
        store.windows = [inWork, alsoWork, loose]
        store.add(10, to: a); store.add(11, to: a)

        let sections = store.sections
        check("one capsule per non-empty group", sections.count == 2, "\(sections.count)")
        check("Main leads the strip", sections.first?.groupID == main)

        let inA = sections.first { $0.groupID == a }?.items.compactMap { $0.windows.first?.id } ?? []
        let inMain = sections.first { $0.groupID == main }?.items.compactMap { $0.windows.first?.id } ?? []
        check("a filed window is drawn in its own capsule", inA.sorted() == [10, 11], "\(inA)")
        check("an unclaimed window falls to Main", inMain == [12], "\(inMain)")
        check("and is drawn exactly once",
              sections.flatMap { $0.items.flatMap { $0.windows.map(\.id) } }.filter { $0 == 12 }.count == 1)
        check("an empty group draws nothing", !sections.contains { $0.groupID == b })

        // A launcher must stand aside while its app has a window on show —
        // otherwise the same icon appears twice, which is the duplicate the
        // whole pin-hiding rule exists to prevent.
        store.pinApp(bundleID: "com.apple.finder", in: a)
        check("the pin was actually created",
              store.pinnedApps(in: a).contains { $0.bundleID == "com.apple.finder" })
        let pinsInA = store.sections.first { $0.groupID == a }?.items.compactMap(\.launcherBundleID) ?? []
        check("a pin hides while its app has a window here",
              !pinsInA.contains("com.apple.finder"), "\(pinsInA)")

        // The same pin in Main, whose Finder window lives in Work: nothing is
        // standing aside for it there, so it draws.
        store.pinApp(bundleID: "com.apple.finder", in: main)
        let pinsInMain = store.sections.first { $0.groupID == main }?.items.compactMap(\.launcherBundleID) ?? []
        check("a pin draws where its app has no window",
              pinsInMain.contains("com.apple.finder"), "\(pinsInMain)")

        // Slot identities are section-scoped: the same pin is now in two
        // capsules, and two views sharing one identity corrupted the switcher's
        // rendering once already.
        let ids = store.sections.flatMap { section in
            section.items.map { "\(section.id)/\($0.id)" }
        }
        check("slot identities are unique across capsules", Set(ids).count == ids.count)
    }

    // MARK: - Clusters

    private static func clustering() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let a = WindowInfo.testInstance(id: 60, bundleID: "com.f", title: "A")
        let b = WindowInfo.testInstance(id: 61, bundleID: "com.f", title: "B")
        store.windows = [a, b]
        store.noteWindowRefs([a, b])
        store.add(60, to: group); store.add(61, to: group)

        // The drag happens inside Work's capsule while focus is somewhere else
        // entirely — which is the case that used to build the cluster in the
        // wrong group, where nothing looks for it.
        store.focusedWindowID = nil
        store.settleFocusForTesting()
        check("the group being acted on is not the active one",
              store.activeGroup.id != group)

        store.combine(60, into: 61, in: group)

        let owner = store.groups.first { $0.id == group }
        check("the cluster is built in the capsule's group",
              owner?.clusters.count == 1, "\(owner?.clusters.count ?? -1)")
        check("Main did not receive the cluster", store.main.clusters.isEmpty)
        check("the cluster holds both windows",
              owner?.clusters.first?.memberIDs.sorted() == [60, 61])

        // It must actually appear in that capsule.
        let section = store.sections.first { $0.groupID == group }
        check("the capsule draws the cluster",
              section?.items.contains { $0.isCluster } == true)

        // The "Group with" list must lead with what you are most likely to want.
        let c = WindowInfo.testInstance(id: 62, bundleID: "com.other", title: "Elsewhere")
        let d = WindowInfo.testInstance(id: 63, bundleID: "com.f", title: "C")
        let e = WindowInfo.testInstance(id: 64, bundleID: "com.f", title: "D")
        store.windows = [a, b, c, d, e]
        store.noteWindowRefs([a, b, c, d, e])
        store.add(62, to: group); store.add(63, to: group); store.add(64, to: group)

        // Everything is listed, including where you are standing — the menu is in
        // strip order, and a gap makes that order harder to read. What you cannot
        // do is group a window with itself, so those entries are marked.
        let fromInside = store.groupWithTargets(in: group)
        check("a window's own cluster is shown", fromInside.contains { $0.isCluster })
        check("but it is not selectable",
              fromInside.first { $0.isCluster }?.isSelf(60) == true)

        let targets = store.groupWithTargets(in: group)
        check("the window itself is listed", targets.contains { $0.windowID == 63 })
        check("the window itself is not selectable",
              targets.first { $0.windowID == 63 }?.isSelf(63) == true)
        check("every other entry is selectable",
              targets.filter { $0.windowID != 63 && !$0.isCluster }.allSatisfy { !$0.isSelf(63) })
        check("the cluster is offered", targets.contains { $0.isCluster })
        check("windows already in a cluster are not offered separately",
              !targets.contains { !$0.isCluster && $0.windowID == 61 })

        // And dissolving finds it without being told which group owns it.
        if let clusterID = owner?.clusters.first?.id {
            store.dissolveCluster(clusterID)
            check("dissolve finds the owning group",
                  store.groups.first { $0.id == group }?.clusters.isEmpty == true)
        }
    }

    /// A cluster must survive its windows being closed and reopened, exactly as
    /// group membership does.
    ///
    /// Reported as "at first my finder in actelligent window group were grouped
    /// together (5), now i open but its ungrouped". Membership was intact on
    /// disk; every group's `clusters` array was empty. `pruneClusters` evicted a
    /// member id the moment its window left the visible list, so the cluster fell
    /// below two members and deleted itself — and nothing put a reopened window
    /// back into a cluster even when it did survive.
    /// A cluster holds **one slot for its whole life**, and closing a member —
    /// including the one at its front — does not move it.
    ///
    /// Reported as a tile that "jumps from one position to the other in the
    /// capsule": two windows stacked together, one closed, and the survivor
    /// appeared somewhere else entirely. Two separate keys were moving under it.
    /// `DeckItem.orderKey` borrowed the cluster's *first live member's* window
    /// key, so closing the front window re-keyed the whole tile to wherever the
    /// next member happened to sit; and a cluster that falls below the two live
    /// windows `foldClusters` needs unfolds into a plain entry, which used to
    /// rank at the survivor's own pre-cluster position — or, if it never had one,
    /// at the far right of the capsule.
    ///
    /// Both halves are asserted here, and the second is the one from the report.
    private static func clusterHoldsOneSlot() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        func keys() -> [String] { items(store, in: group).map(\.orderKey) }

        let a = WindowInfo.testInstance(id: 500, bundleID: "com.finder", title: "Docs", pid: 1)
        let b = WindowInfo.testInstance(id: 501, bundleID: "com.mail", title: "Inbox", pid: 2)
        let c = WindowInfo.testInstance(id: 502, bundleID: "com.notes", title: "Notes", pid: 3)
        let d = WindowInfo.testInstance(id: 503, bundleID: "com.finder", title: "Downloads", pid: 1)
        store.windows = [a, b, c, d]
        store.noteWindowRefs(store.windows)
        for id: CGWindowID in [500, 501, 502, 503] { store.add(id, to: group) }
        store.setOrder(["w500", "w501", "w502", "w503"], in: group)

        // The two Finder windows are stacked together, at the leftmost one's
        // place. Its position is the whole point: a cluster with no slot of its
        // own is unranked, and `applyManualOrder` has nowhere to put an unranked
        // item but the end of the row.
        store.combine(503, into: 500, in: group)
        guard let cluster = store.groups.first(where: { $0.id == group })?.clusters.first
        else { return check("the cluster was made", false) }
        let clusterKey = "c\(cluster.id.uuidString)"

        check("the cluster takes the leftmost member's slot",
              store.order(in: group) == [clusterKey, "w501", "w502"],
              "\(store.order(in: group))")
        check("and it is drawn there",
              keys() == [clusterKey, "w501", "w502"], "\(keys())")

        // The front window closes. The cluster is down to one live member, so it
        // unfolds — and the survivor must be drawn exactly where the cluster was.
        store.windows = [b, c, d]
        check("a cluster that unfolds leaves its survivor in the cluster's place",
              keys() == ["w503", "w501", "w502"], "\(keys())")
        check("and the arrangement still names the cluster, not the survivor",
              store.order(in: group) == [clusterKey, "w501", "w502"],
              "\(store.order(in: group))")

        // Dragging that survivor has to write the key the row *ranks* by, or the
        // tile snaps straight back — the same rule the lone stacked window needs.
        // Dropping on a tile while moving *rightwards* lands past it, which is
        // what makes the last position in a row reachable at all.
        store.moveItem("w503", before: "w502", in: group)
        check("dragging the unfolded survivor moves it",
              keys() == ["w501", "w502", "w503"], "\(keys())")
        store.moveItem("w503", before: "w501", in: group)
        check("and it can be dragged back",
              keys() == ["w503", "w501", "w502"], "\(keys())")

        // Dissolving hands the slot back to the windows it was holding rather
        // than leaving them unranked at the end of the row.
        store.windows = [a, b, c, d]
        store.dissolveCluster(cluster.id, in: group)
        check("dissolving puts the members back where the cluster stood",
              keys() == ["w500", "w503", "w501", "w502"], "\(keys())")
    }

    /// The cluster's slot has to reach disk, or the arrangement comes back with
    /// the cluster on the far right — the same silent loss `.stacked` was added
    /// to `OrderRef` to stop, and invisible until one relaunch later.
    private static func clusterSlotSurvivesRelaunch() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let lead = WindowInfo.testInstance(id: 520, bundleID: "com.editor", title: "Editor")
        let a = WindowInfo.testInstance(id: 521, bundleID: "com.finder", title: "Docs")
        let b = WindowInfo.testInstance(id: 522, bundleID: "com.finder", title: "Downloads")
        let tail = WindowInfo.testInstance(id: 523, bundleID: "com.mail", title: "Inbox")
        let all = [lead, a, b, tail]
        store.windows = all
        store.noteWindowRefs(all)
        for window in all { store.add(window.id, to: group) }
        store.setOrder(["w520", "w521", "w522", "w523"], in: group)
        store.combine(522, into: 521, in: group)
        guard let cluster = store.groups.first(where: { $0.id == group })?.clusters.first
        else { return check("the cluster was made", false) }
        let clusterKey = "c\(cluster.id.uuidString)"
        check("the cluster sits in the middle",
              store.order(in: group) == ["w520", clusterKey, "w523"],
              "\(store.order(in: group))")
        store.saveNow()

        let saved = StateStore.load().groups.first { $0.id == group.uuidString }
        check("the cluster's position is described on disk",
              saved?.order.contains { if case .cluster = $0 { true } else { false } } == true,
              "\(saved?.order.count ?? -1)")

        let relaunched = AppStore()
        relaunched.windows = all
        relaunched.noteWindowRefs(all)
        _ = relaunched.restorePass(against: all)
        check("and it comes back in the middle, not at the end",
              relaunched.order(in: group) == ["w520", clusterKey, "w523"],
              "\(relaunched.order(in: group))")
        check("so the capsule draws it there",
              items(relaunched, in: group).map(\.orderKey) == ["w520", clusterKey, "w523"],
              "\(items(relaunched, in: group).map(\.orderKey))")
    }

    /// A cluster stands where its **lead member** stands, not where its leftmost
    /// member does.
    ///
    /// `combine` puts the drop target first because it is "the one that stays
    /// put", and the tile has always been drawn at that member's slot. Claiming
    /// the leftmost member's slot instead — which is right for a stack, since a
    /// stack has no lead — moves the tile: dropping a window on a target further
    /// along the row builds the cluster back at the first window's place, and
    /// every cluster already on disk is swept to its leftmost member's position
    /// the first time it adopts a slot. Both directions are asserted, because the
    /// two rules agree whenever the lead happens to be leftmost, which is most
    /// fixtures and is why this needs one of its own.
    private static func clusterStandsWhereItsLeadDoes() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        func keys() -> [String] { items(store, in: group).map(\.orderKey) }

        let editor = WindowInfo.testInstance(id: 540, bundleID: "com.editor", title: "Editor")
        let left = WindowInfo.testInstance(id: 541, bundleID: "com.finder", title: "Docs")
        let mail = WindowInfo.testInstance(id: 542, bundleID: "com.mail", title: "Inbox")
        let right = WindowInfo.testInstance(id: 543, bundleID: "com.finder", title: "Downloads")
        let all = [editor, left, mail, right]
        store.windows = all
        store.noteWindowRefs(all)
        for window in all { store.add(window.id, to: group) }
        store.setOrder(["w540", "w541", "w542", "w543"], in: group)

        // The left-hand window is dropped onto the right-hand one, so the
        // right-hand one leads and the cluster belongs at *its* place.
        store.combine(541, into: 543, in: group)
        guard let cluster = store.groups.first(where: { $0.id == group })?.clusters.first
        else { return check("the cluster was made", false) }
        let clusterKey = "c\(cluster.id.uuidString)"
        check("the cluster is made at its target's place, not its leftmost member's",
              store.order(in: group) == ["w540", "w542", clusterKey],
              "\(store.order(in: group))")
        check("and is drawn there",
              keys() == ["w540", "w542", clusterKey], "\(keys())")

        // The same question asked of a cluster that is adopting a slot: the
        // arrangement names both its members, and the lead is the later of them.
        store.setOrder(["w540", "w541", "w542", "w543"], in: group)
        store.pruneClusters()
        check("adoption takes the lead member's slot too",
              store.order(in: group) == ["w540", "w542", clusterKey],
              "\(store.order(in: group))")
    }

    /// A cluster that predates cluster keys keeps the position it already has.
    ///
    /// Every file on disk describes a cluster's slot as a `.window` ref naming
    /// its lead member, since that is the key the tile used to rank by. Left
    /// alone, that key ranks nothing once the cluster ranks by its own id — the
    /// lead window is drawn inside the cluster, not loose — so the tile would go
    /// to the far right of the capsule on the first relaunch after the change.
    /// The precondition is asserted, because a migration test that cannot show
    /// the broken state is not testing the migration.
    private static func clusterAdoptsItsSlot() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        func keys() -> [String] { items(store, in: group).map(\.orderKey) }

        let editor = WindowInfo.testInstance(id: 530, bundleID: "com.editor", title: "Editor")
        let lead = WindowInfo.testInstance(id: 531, bundleID: "com.finder", title: "Docs")
        let other = WindowInfo.testInstance(id: 532, bundleID: "com.finder", title: "Downloads")
        let mail = WindowInfo.testInstance(id: 533, bundleID: "com.mail", title: "Inbox")
        let all = [editor, lead, other, mail]
        store.windows = all
        store.noteWindowRefs(all)
        for window in all { store.add(window.id, to: group) }
        store.combine(532, into: 531, in: group)
        guard let cluster = store.groups.first(where: { $0.id == group })?.clusters.first
        else { return check("the cluster was made", false) }
        let clusterKey = "c\(cluster.id.uuidString)"

        // The arrangement as an older version wrote it: both members' own keys,
        // and nothing naming the cluster.
        store.setOrder(["w530", "w531", "w532", "w533"], in: group)
        check("the old shape really does lose the cluster's place",
              keys() == ["w530", "w533", clusterKey], "\(keys())")

        store.pruneClusters()
        check("the cluster adopts the slot its lead member was holding",
              store.order(in: group) == ["w530", clusterKey, "w533"],
              "\(store.order(in: group))")
        check("so it is drawn where it always was",
              keys() == ["w530", clusterKey, "w533"], "\(keys())")
    }

    /// A window filed by hand is placed once, at the moment it is filed, and does
    /// not move again.
    ///
    /// `flushPendingCaptures` has always given a slot to a window that *opened*
    /// in a capsule; nothing gave one to a window moved here from the tile menu
    /// or dragged in from another capsule, so a hand-filed window stayed unranked
    /// for the rest of its life. An unranked item is drawn beside whichever of
    /// its own application's windows are on the row — so it followed them around,
    /// and went to the far right of the capsule the moment the last one closed.
    private static func handFiledWindowKeepsItsPlace() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let work = store.groups[1].id
        let study = store.groups[2].id

        func keys() -> [String] { items(store, in: work).map(\.orderKey) }

        let finder = WindowInfo.testInstance(id: 600, bundleID: "com.finder",
                                             title: "Docs", pid: 1)
        let mail = WindowInfo.testInstance(id: 601, bundleID: "com.mail",
                                           title: "Inbox", pid: 2)
        let second = WindowInfo.testInstance(id: 602, bundleID: "com.finder",
                                             title: "Downloads", pid: 1)
        store.windows = [finder, mail, second]
        store.noteWindowRefs(store.windows)
        store.add(600, to: work)
        store.add(601, to: work)
        store.setOrder(["w600", "w601"], in: work)

        // Filed into Study first, then moved across — a drag between capsules,
        // which is the path that leaves nothing behind to hold a place.
        store.add(602, to: study)
        store.add(602, to: work)
        check("filing by hand writes a slot beside the app already here",
              store.order(in: work) == ["w600", "w602", "w601"],
              "\(store.order(in: work))")
        check("and the capsule it left keeps no key for it",
              store.order(in: study) == [], "\(store.order(in: study))")

        // The sibling it arrived beside closes. Nothing else about the row has
        // changed, so nothing else about the row may move.
        store.windows = [mail, second]
        check("the hand-filed window does not move when its sibling closes",
              keys() == ["w602", "w601"], "\(keys())")
    }

    private static func clusterSurvivesClosing() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        // The retention rule is "the application is still running", so the
        // fixture has to name an app that genuinely is or the test asserts
        // nothing — the same trap the pin test fell into.
        store.sampleRunningApps(windowOwnerPIDs: [], force: true)
        check("the fixture's app really is running",
              store.runningApps.all.contains("com.apple.finder"))

        func cluster() -> WindowCluster? {
            store.groups.first { $0.id == group }?.clusters.first
        }

        let a = WindowInfo.testInstance(id: 300, bundleID: "com.apple.finder", title: "docs")
        let b = WindowInfo.testInstance(id: 301, bundleID: "com.apple.finder", title: "build")
        let c = WindowInfo.testInstance(id: 302, bundleID: "com.apple.finder", title: "src")
        store.windows = [a, b, c]
        store.noteWindowRefs([a, b, c])
        for id: CGWindowID in [300, 301, 302] { store.add(id, to: group) }
        store.combine(301, into: 300, in: group)
        store.combine(302, into: 300, in: group)
        check("three windows are clustered",
              cluster()?.memberIDs.sorted() == [300, 301, 302],
              "\(cluster()?.memberIDs.sorted() ?? [])")

        // Two of them closed. A dead id is a slot, not rubbish: it is what a
        // reopened window reclaims.
        store.windows = [a]
        store.pruneClusters()
        check("closing members does not dissolve the cluster",
              cluster()?.memberIDs.sorted() == [300, 301, 302],
              "\(cluster()?.memberIDs.sorted() ?? [])")

        // And the dead slots must reach disk as `(app, title)` refs, or the
        // cluster comes back a member short after a relaunch. `persisted(_:)`
        // reads them out of `knownRefs`, so retaining the id is only half of it.
        store.saveNow()
        let onDisk = StateStore.load().groups
            .first { $0.id == group.uuidString }?.clusters.first
        check("the closed members are still persisted",
              onDisk?.members.count == 3, "\(onDisk?.members.count ?? -1)")

        // Reopened under new ids, which is what the red button produces — and
        // under the one-capsule model *nothing claims it back*. The slot is
        // retained so the launcher can hold its place, but the returning window
        // is an ordinary new window and joins the capsule being worked in.
        //
        // Asserted rather than left implicit because it is a deliberate loss: a
        // cluster decays as its windows are closed and reopened, and a test that
        // only checked the retention would not say so.
        let b2 = WindowInfo.testInstance(id: 311, bundleID: "com.apple.finder", title: "build")
        store.windows = [a, b2]
        store.noteWindowRefs([a, b2])
        check("a reopened window does not silently rejoin its old cluster",
              cluster()?.contains(311) == false,
              "\(cluster()?.memberIDs.sorted() ?? [])")
        check("and the dead slot is still held for the launcher",
              cluster()?.contains(301) == true,
              "\(cluster()?.memberIDs.sorted() ?? [])")

        // Growth is still bounded: once the application is gone the slot goes.
        let orphan = freshStore()
        let orphanGroup = orphan.groups[1].id
        let x = WindowInfo.testInstance(id: 320, bundleID: "com.nonexistent.app", title: "X")
        let y = WindowInfo.testInstance(id: 321, bundleID: "com.nonexistent.app", title: "Y")
        orphan.windows = [x, y]
        orphan.noteWindowRefs([x, y])
        orphan.add(320, to: orphanGroup); orphan.add(321, to: orphanGroup)
        orphan.combine(321, into: 320, in: orphanGroup)
        orphan.windows = []
        orphan.sampleRunningApps(windowOwnerPIDs: [], force: true)
        check("the orphan's app really is absent",
              !orphan.runningApps.all.contains("com.nonexistent.app"))
        orphan.pruneClusters()
        // Asserted on this cluster, not on the array: every AppStore here loads
        // the same throwaway state file, so the group can already carry a
        // restored cluster from the checks above.
        check("a cluster of a quit application is dropped",
              orphan.groups.first { $0.id == orphanGroup }?
                  .clusters.contains { $0.contains(320) || $0.contains(321) } == false)
    }


    // MARK: - Edges

    private static func edgeCases() {
        let store = freshStore()
        guard let group = store.groups.first(where: { !$0.isMain })?.id else { return }

        // Dragging something that has no place in the order yet.
        store.setOrder([], in: group)
        store.moveItem("w1", before: "w2", in: group)
        check("dragging with no arrangement does not crash", true)

        // A key that appears twice must not survive a move.
        store.setOrder(["w1", "w2", "w1"], in: group)
        store.moveItem("w1", before: "w2", in: group)
        check("a duplicated key is collapsed by a move",
              store.order(in: group).filter { $0 == "w1" }.count == 1,
              "\(store.order(in: group))")

        // Moving onto itself is a no-op, not a corruption.
        store.setOrder(["w1", "w2"], in: group)
        store.moveItem("w1", before: "w1", in: group)
        check("moving onto itself changes nothing", store.order(in: group) == ["w1", "w2"])

        // An empty layout must still produce a usable width.
        let empty = DeckLayout.compute(items: [], pinnedCount: 0, titlesEnabled: true, maxWidth: 1240)
        check("empty layout has no slots", empty.slots.isEmpty)
        check("empty layout still has a width", empty.totalWidth > 0)

        // A single window on a tiny display must not produce a negative width.
        let tiny = DeckLayout.compute(items: [.window(WindowInfo.testInstance(id: 1, bundleID: "a", title: "t"))],
                                      pinnedCount: 0, titlesEnabled: true, maxWidth: 200)
        check("tiny display yields positive widths", tiny.slots.allSatisfy { $0.width > 0 })
    }

    // MARK: - Running-app state

    private static func runningState() {
        let store = freshStore()
        check("running apps start empty", store.runningApps.all.isEmpty)

        store.sampleRunningApps(windowOwnerPIDs: [], force: true)
        check("sampling finds running applications", !store.runningApps.all.isEmpty)
        check("sampling finds Dock-worthy applications", !store.runningApps.dockApps.isEmpty)
        check("this very process is running", store.runningApps.all.contains(Bundle.main.bundleIdentifier ?? "?")
              || store.runningApps.all.contains("com.apple.finder"))

        // Windows are attributed to their owning application.
        let finder = NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier == "com.apple.finder" }
        if let finder {
            store.sampleRunningApps(windowOwnerPIDs: [finder.processIdentifier], force: true)
            check("an app owning a window is marked as having one",
                  store.runningApps.withWindows.contains("com.apple.finder"))
        }
    }

    /// An application still running after its last window was closed with the red
    /// button must keep an icon on the strip, exactly as the Dock keeps one.
    ///
    /// The bug this exists for was two questions disagreeing about "does this app
    /// have a window". `CGWindowList` keeps listing layer-0 windows for an app
    /// whose windows are all closed — measured on ChatGPT: five of them, one
    /// 1280x668, while Accessibility correctly reported none. So `withWindows`
    /// was built from the window server and said "it has windows", which
    /// suppressed the launcher, while the AX pass said "it has none" and drew no
    /// tile. The application vanished from the strip while the real Dock still
    /// showed it.
    ///
    /// **What this covers and what it does not.** The fix was to source
    /// `windowOwnerPIDs` from the sweep rather than from `server.ownerPIDs`, and
    /// that wiring lives in `WindowEngine` behind a live window server and a real
    /// Accessibility client — neither of which the harness has, so a revert of
    /// that one line would *not* fail here. What this pins down is the store rule
    /// the wiring feeds: a pid set claiming windows suppresses the launcher, and
    /// one that does not claim them draws it. Both directions are asserted,
    /// because the "draws it" half passes on its own with the rule deleted.
    private static func closedWindowLauncher() {
        let store = freshStore()
        let main = store.main.id

        // A real running application, since `runningLaunchers` filters on
        // `activationPolicy == .regular` and cannot be fooled with a fixture.
        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            check("Finder is running to stand in for a closed-window app", false)
            return
        }

        // Rule 1 is about a *transition* — this application had a window, and it
        // closed — so the fixture has to make that transition rather than start
        // from nothing. An app WindowDeck never saw with a window is a different
        // case with a different rule; `launcherWithNoSlotBehindIt` owns it, and
        // without these four lines this case was quietly testing that one.
        let vanished = WindowInfo.testInstance(id: 899, bundleID: "com.apple.finder",
                                               title: "Closed later", pid: finder.processIdentifier)
        store.windows = [vanished]
        store.noteWindowRefs([vanished])

        // Preconditions, asserted rather than assumed: a pin test once passed
        // while pinning nothing at all.
        store.windows = []
        store.sampleRunningApps(windowOwnerPIDs: [], force: true)
        check("the stand-in app is Dock-worthy",
              store.runningApps.dockApps.contains("com.apple.finder"))
        check("and the strip is describing none of its windows",
              !store.windows.contains { $0.bundleID == "com.apple.finder" })
        check("running-app launchers are enabled", store.showRunningApps)

        // A launcher is born from a transition, so the strip cannot be asked
        // about one until the transition has been processed.
        store.updateLaunchers()
        func drawnInMain() -> Bool {
            items(store, in: main).contains { $0.launcherBundleID == "com.apple.finder" }
        }
        check("an app whose last window was closed keeps its icon", drawnInMain(),
              "\(items(store, in: main).map(\.id))")

        // A launcher lasts exactly as long as its process owns no window
        // anywhere, so a pid set claiming windows retracts it — and that set is
        // the *Accessibility* answer, not the window server's. The distinction is
        // the ChatGPT trap: the server keeps listing phantom layer-0 windows for
        // an application whose last window was closed with the red button, and
        // believing those would suppress the launcher for ever. `windowOwnerPIDs`
        // comes from `AXSweeper.Output.pidsWithWindows` precisely so that a pid in
        // it means Accessibility really described a window.
        store.sampleRunningApps(windowOwnerPIDs: [finder.processIdentifier], force: true)
        store.updateLaunchers()
        check("a pid owning a window anywhere removes it", !drawnInMain(),
              "\(items(store, in: main).map(\.id))")

        store.sampleRunningApps(windowOwnerPIDs: [], force: true)
        store.updateLaunchers()
        check("it comes back once the pid owns nothing again", drawnInMain())

        // The other half of the retraction rule, and not redundant: `runningApps`
        // is re-sampled at most every 1.5s, so a window that has just been
        // described has to take the launcher away on the tick it arrives rather
        // than whenever the sample next catches up. Here the sample still says
        // "windowless" and the window list disagrees.
        let real = WindowInfo.testInstance(id: 900, bundleID: "com.apple.finder",
                                           title: "Documents", pid: finder.processIdentifier)
        store.windows = [real]
        store.noteWindowRefs([real])
        store.updateLaunchers()
        check("the capsule reclaiming the app removes its launcher", !drawnInMain(),
              "\(items(store, in: main).map(\.id))")

        // And it comes back once that window closes again, so the difference is
        // the window and nothing else.
        store.windows = []
        store.sampleRunningApps(windowOwnerPIDs: [], force: true)
        store.updateLaunchers()
        check("closing it again brings the icon back", drawnInMain())
    }

    /// Where a newly opened window is drawn inside its capsule.
    ///
    /// Beside its own application if that application is already on this row, and
    /// otherwise at the very end. The second half is the part that was broken:
    /// `applyManualOrder` returns early on an empty `order`, so a capsule with no
    /// saved arrangement fell back to the sweep's own sort — by application name —
    /// and a new TextEdit window landed wherever "TextEdit" happened to sort.
    ///
    /// Both halves are asserted, and the empty-arrangement case is asserted with
    /// the incoming window placed *first* in the window list, which is what the
    /// app-name sort would produce. Without that the fixture would pass with the
    /// fix reverted, exactly as the frame-nil fixture once did.
    private static func newWindowPlacement() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a capsule exists", false) }
        let group = store.groups[1].id
        store.endLaunchGraceForTesting()

        func keys() -> [String] { items(store, in: group).map(\.orderKey) }

        // A capsule with no arrangement at all, holding one window. The arriving
        // window's app sorts *before* it, so an app-name sort would draw it left.
        let zoom = WindowInfo.testInstance(id: 400, bundleID: "com.zoom", title: "Zoom", pid: 1)
        store.windows = [zoom]
        store.noteWindowRefs(store.windows)
        store.add(400, to: group)
        // Cleared deliberately: filing by hand gives a window a slot, and this
        // case is about a capsule that has no arrangement at all — the state a
        // fresh install is in, and the one `applyManualOrder`'s early return
        // used to fall through to the sweep's app-name sort in.
        store.setOrder([], in: group)
        check("the capsule starts with no arrangement", store.order(in: group).isEmpty,
              "\(store.order(in: group))")

        let text = WindowInfo.testInstance(id: 401, bundleID: "com.textedit",
                                           title: "Untitled", pid: 2)
        store.windows = [text, zoom]            // as the app-name sort would give it
        store.noteWindowRefs(store.windows)
        store.focusedWindowID = 400
        store.settleFocusForTesting()
        store.captureNewWindows([401], focusHint: 400)
        check("a new app lands at the end even with no arrangement",
              keys() == ["w400", "w401"], "\(keys())")

        // A second window of an application already here goes beside the first,
        // not at the end.
        let text2 = WindowInfo.testInstance(id: 402, bundleID: "com.textedit",
                                            title: "Notes", pid: 2)
        let mail = WindowInfo.testInstance(id: 403, bundleID: "com.mail", title: "Inbox", pid: 3)
        store.windows = [text, text2, zoom, mail]
        store.noteWindowRefs(store.windows)
        store.settleFocusForTesting()
        store.captureNewWindows([403], focusHint: 400)   // a third app, to the end
        store.settleFocusForTesting()
        store.captureNewWindows([402], focusHint: 400)   // beside its sibling
        check("a second window of a known app lands beside it",
              keys() == ["w400", "w401", "w402", "w403"], "\(keys())")

        // A pinned application is not a new one: its window takes the pin's place
        // rather than the end of the row. This is the "provided not pinned" carve
        // out, and without it a pinned app's window would jump to the far right
        // the first time it opened.
        let pinned = freshStore()
        let pinGroup = pinned.groups[1].id
        pinned.endLaunchGraceForTesting()
        let other = WindowInfo.testInstance(id: 410, bundleID: "com.zoom", title: "Zoom", pid: 1)
        pinned.windows = [other]
        pinned.noteWindowRefs(pinned.windows)
        pinned.add(410, to: pinGroup)
        // A real pin, not just its order key. The two are separable — `unpin`
        // removes the app and leaves the key behind — and a key standing for a
        // pin that no longer exists must not attract a window any more than a
        // dead window's key does, which is asserted below.
        pinned.pin(PinnedApp(bundleID: "com.finder", name: "Finder"), in: pinGroup)
        pinned.setOrder(["pcom.finder", "w410"], in: pinGroup)
        check("the fixture really pinned the app",
              pinned.isPinned("com.finder", in: pinGroup))
        let finderWindow = WindowInfo.testInstance(id: 411, bundleID: "com.finder",
                                                   title: "Documents", pid: 4)
        pinned.windows = [other, finderWindow]
        pinned.noteWindowRefs(pinned.windows)
        pinned.focusedWindowID = 410
        pinned.settleFocusForTesting()
        pinned.captureNewWindows([411], focusHint: 410)
        check("a pinned app's window takes the pin's place, not the end",
              pinned.order(in: pinGroup) == ["pcom.finder", "w411", "w410"],
              "\(pinned.order(in: pinGroup))")

        // Unpinned, the key stays in the arrangement and stands for nothing, so
        // the next window of that app belongs at the end of the row.
        pinned.unpin("com.finder", in: pinGroup)
        check("unpinning leaves the key behind",
              pinned.order(in: pinGroup).contains("pcom.finder"),
              "\(pinned.order(in: pinGroup))")
        let second = WindowInfo.testInstance(id: 412, bundleID: "com.finder",
                                             title: "Downloads", pid: 4)
        pinned.windows = [other, finderWindow, second]
        pinned.noteWindowRefs(pinned.windows)
        pinned.settleFocusForTesting()
        pinned.captureNewWindows([412], focusHint: 410)
        check("but a window of that app still lands beside its own sibling",
              pinned.order(in: pinGroup) == ["pcom.finder", "w411", "w412", "w410"],
              "\(pinned.order(in: pinGroup))")

        // A key left behind by a *closed* window is not its application being on
        // the row, and it must not attract the next window of that application.
        // The key stays in the arrangement deliberately — it is what holds a
        // launcher's slot while the app runs — so the affinity scan resolved it
        // through `knownRefs`, found the application it used to belong to, and
        // dropped the new window into the middle of the row. Measured on the live
        // state file: Actelligent's arrangement held two dead Terminal keys, one
        // at index 6 of 21, and a Terminal opened with nothing of Terminal drawn
        // there landed inside the row rather than at the end.
        //
        // Asserted with the dead key placed *first*, so a scan that still matches
        // it puts the new window at index 1 — nowhere near the end, whatever else
        // changes about the row.
        let stale = freshStore()
        let staleGroup = stale.groups[1].id
        stale.endLaunchGraceForTesting()
        let closed = WindowInfo.testInstance(id: 420, bundleID: "com.terminal",
                                             title: "Old shell", pid: 5)
        let neighbour = WindowInfo.testInstance(id: 421, bundleID: "com.zoom",
                                                title: "Zoom", pid: 1)
        stale.windows = [closed, neighbour]
        stale.noteWindowRefs(stale.windows)
        stale.add(420, to: staleGroup)
        stale.add(421, to: staleGroup)
        stale.setOrder(["w420", "w421"], in: staleGroup)

        // The Terminal window closes. Its key stays — that is the point — and
        // `knownRefs` still remembers which application it belonged to.
        stale.windows = [neighbour]
        stale.noteWindowRefs(stale.windows)
        check("the dead key really is still in the arrangement",
              stale.order(in: staleGroup) == ["w420", "w421"], "\(stale.order(in: staleGroup))")

        let reopened = WindowInfo.testInstance(id: 422, bundleID: "com.terminal",
                                               title: "New shell", pid: 5)
        stale.windows = [neighbour, reopened]
        stale.noteWindowRefs(stale.windows)
        stale.focusedWindowID = 421
        stale.settleFocusForTesting()
        stale.captureNewWindows([422], focusHint: 421)
        check("a dead key does not attract the next window of its app",
              stale.order(in: staleGroup) == ["w420", "w421", "w422"],
              "\(stale.order(in: staleGroup))")
        check("and the strip draws it at the end of the capsule",
              items(stale, in: staleGroup).map(\.orderKey) == ["w421", "w422"],
              "\(items(stale, in: staleGroup).map(\.orderKey))")
    }

    /// The three launcher rules, and the closing order that decides between them.
    ///
    /// One launcher per application, born in the capsule whose window of it
    /// survived longest, standing still there for as long as the application has
    /// no window anywhere. Closing order is what picks the capsule — it was the
    /// first thing asked about this design and it is the only thing the rules are
    /// sensitive to, so it is asserted directly rather than inferred from a
    /// single path.
    /// The regressions a review caught in the launcher rules. Each of these is a
    /// case the rest of the suite cannot reach, and each was a real defect.
    private static func launcherRegressions() {
        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            return check("Finder is running to stand in for a closed-window app", false)
        }
        let pid = finder.processIdentifier

        // A pinned application must not also draw a launcher. `pins(alongside:)`
        // hides a pin behind a live window of its app, but it knows nothing about
        // launchers — so the capsule drew the pin and the launcher as two
        // identical adjacent icons. Worse in Main, where the launcher has no
        // member slot and falls back to `p<bundleID>`, the pin's own order key.
        let store = freshStore()
        let work = store.groups[1].id
        let window = WindowInfo.testInstance(id: 920, bundleID: "com.apple.finder",
                                             title: "Doc", pid: pid)
        store.windows = [window]
        store.noteWindowRefs(store.windows)
        store.add(920, to: work)
        store.pinApp(bundleID: "com.apple.finder", in: work)
        guard store.isPinned("com.apple.finder", in: work) else {
            return check("the fixture really pinned Finder", false)
        }
        store.windows = []
        store.noteWindowRefs([])
        store.sampleRunningApps(windowOwnerPIDs: [], force: true)
        store.updateLaunchers()
        let icons = items(store, in: work).filter { $0.launcherBundleID == "com.apple.finder" }
        check("a pinned app draws one icon, not a pin and a launcher",
              icons.count == 1, "\(icons.count)")

        // Main's arrangement must be pruned like everyone else's. Main has no
        // membership, so the sweep that drops dead order keys never walked it —
        // and `placeInArrangement` now mints a key for every window captured
        // there, so nothing ever removed them.
        let grow = freshStore()
        grow.endLaunchGraceForTesting()
        let mainID = grow.main.id
        let gone = WindowInfo.testInstance(id: 930, bundleID: "com.nonexistent.app",
                                           title: "Ghost", pid: 4242)
        grow.windows = [gone]
        grow.noteWindowRefs(grow.windows)
        grow.focusedWindowID = 930
        grow.settleFocusForTesting()
        grow.captureNewWindows([930], focusHint: 930)
        check("the window took a key in Main's arrangement",
              grow.order(in: mainID).contains("w930"), "\(grow.order(in: mainID))")
        grow.windows = []
        grow.noteWindowRefs([])
        grow.sampleRunningApps(windowOwnerPIDs: [], force: true)
        grow.forcePruneForTesting()
        check("Main's arrangement drops the key once the app is gone",
              !grow.order(in: mainID).contains("w930"), "\(grow.order(in: mainID))")
    }


    /// ⌘` and the hover list must list a stacked application's windows in the
    /// same order.
    ///
    /// They did not. `stackApp` takes the members' own keys, so `applyManualOrder`
    /// — which is what `.stripOrder` cycling reuses — had nothing to rank them by
    /// and left them in the sweep's order, while the hover list read the order the
    /// stack recorded. Reported as "order in ⌘` is different from the order in the
    /// titles on hover for the 7 VS Code windows".
    ///
    /// Asserted as *agreement* rather than against a literal list, because the
    /// bug is the two disagreeing — pinning both to a constant would let them
    /// drift together to something wrong and still pass.
    private static func cyclingAgreesWithTheHoverList() {
        let store = freshStore()
        guard let group = store.groups.first(where: { !$0.isMain })?.id else { return }
        store.cycleOrder = .stripOrder

        // `windows` ascending, the arrangement descending, so the sweep's order
        // and the user's differ and a fallback to either is visible.
        let windows = [("A", 941), ("B", 942), ("C", 943), ("D", 944)].map {
            WindowInfo.testInstance(id: CGWindowID($0.1), bundleID: "com.editor",
                                    title: $0.0, pid: 11)
        }
        store.windows = windows
        store.noteWindowRefs(windows)
        for window in windows { store.add(window.id, to: group) }
        store.setOrder(["w944", "w943", "w942", "w941"], in: group)
        store.stackApp(bundleID: "com.editor", in: group)

        let listed = store.stackWindowsInArrangement(windows, in: group).map(\.id)
        check("the hover list shows the arrangement",
              listed == [944, 943, 942, 941], "\(listed)")

        store.focusedWindowID = 944
        store.settleFocusForTesting()
        let cycled = store.cycleCandidates(appOnly: true).map(\.id)
        check("⌘` lists them in the same order as the hover list",
              cycled == listed, "cycle \(cycled) vs list \(listed)")
    }

    /// Stacking must not discard how its windows were arranged.
    ///
    /// `stackApp` deletes the members' own `w<id>` keys when it takes their slot,
    /// and `unstackApp` used to expand the slot back into `stackKeys`' order —
    /// which is the *sweep's* order, by application name then title then id, not
    /// the user's. So arranging four windows and stacking them threw the
    /// arrangement away, and unstacking handed back something else. Reported as
    /// "if I reorder them, stack them, then hover, the order should be reflected
    /// — but it doesn't work", and for unstacking too.
    ///
    /// The record is kept outside `order`, in `stackedOrder`. Putting the member
    /// keys back into the arrangement instead was tried first and collides with
    /// dragging: `draggedKey` maps a stacked window to `s<bundle>`, so `moveItem`
    /// moves the slot and strands the member keys. Eight existing cases caught
    /// it, which is the argument for having them.
    private static func stackRemembersItsArrangement() {
        let store = freshStore()
        guard let group = store.groups.first(where: { !$0.isMain })?.id else { return }

        // `windows` ascending, the arrangement descending. They must differ, or
        // `stackKeys` — which reads `windows` — happens to agree with the
        // arrangement and the case passes with the fix reverted. It did.
        let windows = [("A", 901), ("B", 902), ("C", 903), ("D", 904)].map {
            WindowInfo.testInstance(id: CGWindowID($0.1), bundleID: "com.browser",
                                    title: $0.0, pid: 7)
        }
        store.windows = windows
        store.noteWindowRefs(windows)
        for window in windows { store.add(window.id, to: group) }
        let arranged = ["w904", "w903", "w902", "w901"]
        store.setOrder(arranged, in: group)

        store.stackApp(bundleID: "com.browser", in: group)
        check("the arrangement is recorded when the app is stacked",
              store.groups.first { $0.id == group }?.stackedOrder["com.browser"] == arranged,
              "\(store.groups.first { $0.id == group }?.stackedOrder["com.browser"] ?? [])")

        // What the hover list draws.
        let listed = store.stackWindowsInArrangement(windows, in: group).map(\.id)
        check("the list shows them in that order, not the sweep's",
              listed == [904, 903, 902, 901], "\(listed)")

        // And it survives the round trip to disk, which is where a new field
        // most often quietly does nothing.
        store.saveNow()
        let relaunched = AppStore()
        check("the record reaches disk and comes back",
              relaunched.groups.first { $0.id == group }?.stackedOrder["com.browser"] == arranged,
              "\(relaunched.groups.first { $0.id == group }?.stackedOrder["com.browser"] ?? [])")

        store.unstackApp(bundleID: "com.browser", in: group)
        check("unstacking gives back the order it was given, not the sweep's",
              store.order(in: group) == arranged, "\(store.order(in: group))")
        check("and the record is spent once the stack is gone",
              store.groups.first { $0.id == group }?.stackedOrder["com.browser"] == nil)
    }

    /// **An application's icon holds one position through open → close → open**,
    /// whatever kind of item is standing in for it.
    ///
    /// An application is drawn as a window, a stack, a launcher or a pin, and
    /// which one changes as windows come and go. Resolving each kind's position
    /// separately means the icon moves every time the kind changes, and that is
    /// the whole family of "it jumps when I press the red button" reports. They
    /// were fixed one shape at a time, and each fix let the next shape through:
    ///
    /// * a launcher in Main fell back to `p<bundleID>`, a key no arrangement held;
    /// * a pin hidden behind a live window never got a key at all;
    /// * `unpin` leaves its key behind, so an *unpinned* application's launcher
    ///   ranked at that stale key while its live window, having none, was swept
    ///   to the end — measured on ChatGPT, `pcom.openai.codex` at index 58 of
    ///   Main's 70 keys.
    ///
    /// So this asserts the rule rather than the shapes: the index is taken at
    /// each phase and every phase must agree.
    private static func anAppsIconNeverMovesAcrossACloseCycle() {
        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            return check("Finder is running to stand in for a real app", false)
        }
        let pid = finder.processIdentifier

        // Each fixture names how the capsule's arrangement talks about the app.
        // A capsule that says *nothing* about an application is deliberately not
        // in this list, and the omission is a known gap rather than an oversight.
        // With no key to share, an unranked launcher and an unranked window still
        // land in different regions of the row, because `items(in:)` emits
        // launchers ahead of windows: measured at index 5 against index 23 in a
        // Main full of launchers. Fixing that means giving an application a slot
        // it never had, which is a new decision, not this rule.
        for (label, seed) in [("its window's own key", "w960"),
                              ("a stale pin key left behind by unpin", "pcom.apple.finder")] {
            let store = freshStore()
            // Main, because that is where every report came from and where the
            // shapes actually differ: a named capsule resolves a launcher from
            // its dead member ids, while Main has none — its membership is the
            // complement — so a launcher there falls back to `p<bundleID>`, and
            // that is the key `unpin` leaves lying around.
            let work = store.main.id
            store.showRunningApps = true

            let subject = WindowInfo.testInstance(id: 960, bundleID: "com.apple.finder",
                                                  title: "Subject", pid: pid)
            let others = (1...3).map {
                WindowInfo.testInstance(id: CGWindowID(970 + $0), bundleID: "com.other",
                                        title: "Other \($0)", pid: pid &+ 1)
            }
            store.windows = [others[0], subject, others[1], others[2]]
            store.noteWindowRefs(store.windows)
            for window in store.windows { store.add(window.id, to: work) }
            // The subject sits in the middle: at either end, an icon swept to the
            // end of the row and one correctly held are the same index.
            store.setOrder(["w971", seed, "w972", "w973"], in: work)
            store.sampleRunningApps(windowOwnerPIDs: [pid, pid &+ 1], force: true)
            store.updateLaunchers()

            func indexOfSubject() -> Int? {
                items(store, in: work).firstIndex { $0.appKeys.contains("bcom.apple.finder") }
            }
            let open = indexOfSubject()
            check("[\(label)] the app is drawn while its window is open",
                  open != nil, "absent")

            store.windows = others
            store.noteWindowRefs(store.windows)
            store.sampleRunningApps(windowOwnerPIDs: [pid &+ 1], force: true)
            store.updateLaunchers()
            let closed = indexOfSubject()
            check("[\(label)] closing the window does not move the icon",
                  closed == open, "was \(open.map(String.init) ?? "-"), now \(closed.map(String.init) ?? "-")")

            store.windows = [others[0], subject, others[1], others[2]]
            store.noteWindowRefs(store.windows)
            store.sampleRunningApps(windowOwnerPIDs: [pid, pid &+ 1], force: true)
            store.updateLaunchers()
            let reopened = indexOfSubject()
            check("[\(label)] reopening it does not move the icon either",
                  reopened == open, "was \(open.map(String.init) ?? "-"), now \(reopened.map(String.init) ?? "-")")
        }
    }

    /// A drag lands where it was dropped even when the tile it was dropped on has
    /// no key in the arrangement.
    ///
    /// `moveItem` looks the target up with `firstIndex(of:)` and appends to the
    /// end of the row when it finds nothing, so dropping onto an unranked tile
    /// silently did nothing you could predict. That is the ordinary case in a
    /// capsule whose arrangement is full of keys from earlier boots: measured in
    /// Main, whose seven TextEdit keys all named windows from previous boots
    /// (112, 132, 4843, 9865, 23388…) while every live TextEdit window was
    /// unranked. Reported as TextEdit in Main not being draggable at all.
    ///
    /// Only the *target* is given a place. Ranking the moved key here instead
    /// would change `movingRight` from "unplaced, so drop before the target" into
    /// a direction, which flips which side of the target it lands on — and the
    /// existing `newWindowPlacement` case catches exactly that.
    private static func dragLandsOnAnUnrankedNeighbour() {
        let store = freshStore()
        guard let group = store.groups.first(where: { !$0.isMain })?.id else { return }

        let a = WindowInfo.testInstance(id: 900, bundleID: "com.a", title: "A", pid: 1)
        let sibling = WindowInfo.testInstance(id: 901, bundleID: "com.a", title: "A2", pid: 1)
        let b = WindowInfo.testInstance(id: 902, bundleID: "com.b", title: "B", pid: 2)
        let c = WindowInfo.testInstance(id: 903, bundleID: "com.c", title: "C", pid: 3)
        store.windows = [a, sibling, b, c]
        store.noteWindowRefs(store.windows)
        for id in [900, 901, 902, 903] { store.add(CGWindowID(id), to: group) }
        // The arrangement keeps one key and forgets the rest, which is the state
        // a capsule is in after a reboot: its keys name windows that are gone.
        store.setOrder(["w903"], in: group)

        check("only one live window is ranked",
              items(store, in: group).map(\.orderKey) == ["w903", "w900", "w901", "w902"],
              "\(items(store, in: group).map(\.orderKey))")

        // Dropped onto a tile that has no key of its own.
        store.moveItem("w903", before: "w902", in: group)
        let after = items(store, in: group).map(\.orderKey)
        check("the drop target is where the dragged tile came to rest",
              after.firstIndex(of: "w903").map { $0 + 1 } == after.firstIndex(of: "w902"),
              "\(after)")
    }

    /// An application returns to its capsule after a reboot even when no saved
    /// title can match.
    ///
    /// Membership restores by app + exact title, which is sound for a document
    /// and a coin flip for everything else. Outlook names its main window after
    /// the selected mail folder, so the entry saved in Rooming was
    /// `Untitled • manc3642@ox.ac.uk` — an unsent draft — while the two windows
    /// it actually came back with after a restart were named after folders.
    /// Nothing could bind and the capsule silently lost the application.
    ///
    /// A bundle id means the same thing after a reboot as before one, which is
    /// what makes this recoverable when a title cannot be.
    private static func appReturnsToItsCapsuleAfterAReboot() {
        let store = freshStore()
        guard let work = store.groups.first(where: { !$0.isMain })?.id else { return }

        let before = WindowInfo.testInstance(id: 1389, bundleID: "com.microsoft.Outlook",
                                             title: "Sent • me@example.com")
        store.windows = [before]
        store.noteWindowRefs(store.windows)
        store.add(1389, to: work)
        check("the window is filed before the reboot",
              store.groups.first { $0.id == work }?.memberIDs.contains(1389) == true)
        store.saveNow()

        // The reboot: a new window id, and a *different* title, because the
        // application came back showing a different folder.
        let after = WindowInfo.testInstance(id: 252, bundleID: "com.microsoft.Outlook",
                                            title: "Inbox • me@example.com")
        let relaunched = AppStore()
        relaunched.windows = [after]
        relaunched.noteWindowRefs(relaunched.windows)
        _ = relaunched.restorePass(against: [after])
        check("the application returns to its capsule anyway",
              relaunched.groups.first { $0.id == work }?.memberIDs.contains(252) == true,
              "\(relaunched.groups.first { $0.id == work }?.memberIDs.sorted() ?? [])")

        // Applied once, then spent. Main's membership is the complement of every
        // other capsule's, so "no capsule claims this" and "the user put this in
        // Main" are the same reading — a rule that kept firing would drag the
        // window back out on the next pass.
        let mainID = relaunched.main.id
        relaunched.add(252, to: mainID)
        _ = relaunched.restorePass(against: [after])
        check("a window moved to Main afterwards is left alone",
              relaunched.groups.first { $0.id == work }?.memberIDs.contains(252) == false,
              "\(relaunched.groups.first { $0.id == work }?.memberIDs.sorted() ?? [])")
    }

    /// An application with windows in several capsules has no home capsule, and
    /// must not acquire one halfway through a restore.
    ///
    /// The reported bug: Main's stack of five Chrome windows lost its icon
    /// entirely. Measured from the live log — five Chrome windows filed out of
    /// Main into another capsule 1.2s after launch:
    ///
    /// ```
    /// 11:43:17.979 member  file window 707 into Claude Switcher (now 2 members)
    /// 11:43:17.980 member  window 707 (com.google.Chrome) sent to its app's home capsule
    /// ```
    ///
    /// With no Chrome window left in Main, `foldAppStacks` had nothing to fold
    /// and the tile was simply not drawn. The state file showed Chrome filed in
    /// *three* capsules, which is precisely the case `noteAppHomes` refuses to
    /// record a home for — but it asked only the live `memberIDs`, and at the
    /// moment it was asked the other capsules had not bound theirs yet. One
    /// capsule's windows come back with the titles they were saved under, the
    /// rest do not, and for that pass the application looks as though it lives
    /// in one place.
    private static func anAppSpreadAcrossCapsulesHasNoHome() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("three capsules exist", false) }
        let mainID = store.main.id
        let work = store.groups[1].id
        let study = store.groups[2].id

        let inWork = WindowInfo.testInstance(id: 800, bundleID: "com.browser",
                                             title: "Work page", pid: 42)
        let inStudy = WindowInfo.testInstance(id: 801, bundleID: "com.browser",
                                              title: "Study page", pid: 42)
        let inMain = (1...5).map {
            WindowInfo.testInstance(id: CGWindowID(700 + $0), bundleID: "com.browser",
                                    title: "Main \($0)", pid: 42)
        }
        store.windows = [inWork, inStudy] + inMain
        store.noteWindowRefs(store.windows)
        store.add(800, to: work)
        store.add(801, to: study)
        store.stackApp(bundleID: "com.browser", in: mainID)
        check("precondition: Main draws the browser's five windows as one stack",
              items(store, in: mainID).first(where: \.isStack)?.windows.count == 5,
              "\(items(store, in: mainID).first(where: \.isStack)?.windows.count ?? -1)")
        store.saveNow()

        // The relaunch. Work's window comes back under the title it was saved
        // with, so it binds on the first pass; Study's comes back showing
        // something else, so it never does — which is what makes the browser
        // look as though it lives in Work alone.
        let relaunched = AppStore()
        let workAgain = WindowInfo.testInstance(id: 900, bundleID: "com.browser",
                                                title: "Work page", pid: 43)
        let studyAgain = WindowInfo.testInstance(id: 901, bundleID: "com.browser",
                                                 title: "Some other page", pid: 43)
        let mainAgain = (1...5).map {
            WindowInfo.testInstance(id: CGWindowID(910 + $0), bundleID: "com.browser",
                                    title: "Main \($0)", pid: 43)
        }
        check("precondition: the stack rule survived the relaunch",
              relaunched.isStacked("com.browser", in: relaunched.main.id))

        relaunched.windows = [workAgain, studyAgain] + mainAgain
        // Three refreshes, in the order `AppDelegate` runs them: the home is
        // recorded from `noteWindowRefs` and read by `restorePass`, so a single
        // pass cannot show the fault.
        for _ in 0..<3 {
            relaunched.noteWindowRefs(relaunched.windows)
            _ = relaunched.restorePass(against: relaunched.windows)
        }

        check("the capsule whose title matched gets its own window back",
              relaunched.groups.first { $0.id == work }?.memberIDs.contains(900) == true,
              "\(relaunched.groups.first { $0.id == work }?.memberIDs.sorted() ?? [])")
        let dragged = Set(mainAgain.map(\.id))
        check("but Main's windows of that application are left where they are",
              relaunched.groups.contains { !$0.isMain && !$0.memberIDs.isDisjoint(with: dragged) } == false,
              "\(relaunched.groups.filter { !$0.isMain }.map { "\($0.name): \($0.memberIDs.sorted())" })")
        relaunched.saveNow()

        // And a second relaunch, where *nothing* binds — every window comes back
        // showing something else. This is the live case: the home recorded from
        // the pass above is on disk, no capsule has claimed a window of the
        // application yet, and the five windows the user stacked in Main are
        // sitting there unfiled with nothing to say they were put there.
        let again = AppStore()
        let strays = (1...5).map {
            WindowInfo.testInstance(id: CGWindowID(920 + $0), bundleID: "com.browser",
                                    title: "Renamed \($0)", pid: 44)
        }
        again.windows = strays
        for _ in 0..<3 {
            again.noteWindowRefs(again.windows)
            _ = again.restorePass(against: again.windows)
        }
        check("after a second relaunch Main's windows are still Main's",
              again.groups.contains { !$0.isMain && !$0.memberIDs.isEmpty } == false,
              "\(again.groups.filter { !$0.isMain }.map { "\($0.name): \($0.memberIDs.sorted())" })")
        check("so Main still draws the stack",
              items(again, in: again.main.id).first(where: \.isStack)?.windows.count == 5,
              "\(items(again, in: again.main.id).first(where: \.isStack)?.windows.count ?? -1)")
    }

    /// A recorded home must not outlive every trace of the app it names.
    ///
    /// `noteAppHomes` only revisits a bundle ID it finds in some capsule's
    /// members or saved references this pass — so once an app has neither,
    /// anywhere, it never appears in that scan again, and its old row just
    /// sits there. The next unclaimed window of that app — a sleep/wake gap
    /// is enough to make an existing window look like one — was then sent
    /// straight back to a capsule it had genuinely left.
    ///
    /// Measured on WhatsApp: state.json named a capsule as its home with zero
    /// live members and zero saved references anywhere for that bundle.
    ///
    /// The fallback itself only ever fires for an app with no window filed
    /// anywhere (`appReturnsToItsCapsuleAfterAReboot` covers that it works),
    /// so the way to reach an orphaned entry without needing a real reboot
    /// is the other path that clears an app out of a capsule: dragging its
    /// one window straight to Main. `add(_:to:)` calls `noteAppHomes()` as
    /// part of that same move, which is exactly where the entry must be
    /// purged rather than surviving on the strength of a home it just left.
    private static func anOrphanedAppHomeIsPurged() {
        let store = freshStore()
        let work = store.groups[1].id
        let mainID = store.main.id
        let bundleID = "com.chat.app"

        let window = WindowInfo.testInstance(id: 500, bundleID: bundleID,
                                             title: "Chat", pid: 90)
        store.windows = [window]
        store.noteWindowRefs(store.windows)
        store.add(500, to: work)          // records Work as the app's home
        store.add(500, to: mainID)        // and now leaves it — home should go too

        let returning = WindowInfo.testInstance(id: 501, bundleID: bundleID,
                                                title: "Chat", pid: 91)
        _ = store.restorePass(against: [returning])
        check("an app moved out of its recorded home does not pull the next window back into it",
              store.group(of: 501).id == mainID,
              "\(store.group(of: 501).name)")
    }

    /// **A capsule's written-down claim is torn up when the window leaves it.**
    ///
    /// `add` cleared the live membership and the order key and stopped there, so
    /// the capsule kept its `savedMembers` reference — the only description of
    /// membership that survives a relaunch. Three consequences follow from one
    /// leftover, and together they form a loop that cannot break on its own: the
    /// capsule takes the window back at the next launch; `noteAppHomes` counts
    /// that reference as a vote for the capsule, which **Main cannot answer**
    /// because its membership is the complement and is written nowhere; and the
    /// home rule then files the next unclaimed window of the application there,
    /// which makes the claim live again and renews the reference.
    ///
    /// Measured on WhatsApp. Actelligent held references for `‎WhatsApp` and for
    /// `‎Zhao Cheng - WhatsApp voice call` while Main's arrangement held the
    /// window's slot; the window was drawn in Main on launch and taken out of it
    /// nine milliseconds later — `window 12846 (net.whatsapp.WhatsApp) sent to
    /// its app's home capsule`. The call window is why it was permanent: that
    /// title will never exist again, so no restore could ever match the reference
    /// off, and it voted for Actelligent forever.
    ///
    /// The alternative — judging a home from live members alone — was tried and
    /// is not available: an application returning after a reboot under a title
    /// nothing can match has no live member anywhere either, and
    /// `appReturnsToItsCapsuleAfterAReboot` fails on it. The two are the same
    /// data; only the moment the window moves can tell them apart.
    private static func aCapsuleLosesItsClaimWhenTheWindowLeaves() {
        let store = freshStore()
        let work = store.groups[1].id
        let mainID = store.main.id
        let bundleID = "net.chat.app"

        let window = WindowInfo.testInstance(id: 12846, bundleID: bundleID,
                                             title: "Chat", pid: 90)
        store.windows = [window]
        store.noteWindowRefs(store.windows)
        store.add(12846, to: work)
        store.saveNow()

        // What a relaunch looks like: the reference is on disk, the window comes
        // back, and the capsule binds it. Asserted rather than assumed — a case
        // whose capsule never held a reference cannot test one being torn up.
        let live = AppStore()
        live.windows = [window]
        live.noteWindowRefs(live.windows)
        check("the capsule wrote a claim to disk",
              live.groups.first { $0.id == work }?.savedMembers.contains { $0.bundleID == bundleID } == true,
              "\(live.groups.first { $0.id == work }?.savedMembers ?? [])")

        // And the leftover that makes it permanent: a window whose title can
        // never occur again, so no restore can ever match it off.
        if let index = live.groups.firstIndex(where: { $0.id == work }) {
            live.groups[index].savedMembers.append(
                MemberRef(bundleID: bundleID, title: "Mom - voice call", windowID: 777))
        }

        // The user drags it to Main.
        live.add(12846, to: mainID)
        check("the capsule's claim on that window is gone",
              live.groups.first { $0.id == work }?.savedMembers.contains { $0.windowID == 12846 } == false,
              "\(live.groups.first { $0.id == work }?.savedMembers ?? [])")
        check("but a claim on a different window of the same app is untouched",
              live.groups.first { $0.id == work }?.savedMembers.contains { $0.windowID == 777 } == true)

        // The whole point: it stays in Main across the relaunch rather than being
        // pulled back by a claim nothing tore up.
        live.saveNow()
        let relaunched = AppStore()
        relaunched.windows = [window]
        relaunched.noteWindowRefs(relaunched.windows)
        _ = relaunched.restorePass(against: [window])
        check("so it is still drawn in Main after a relaunch",
              relaunched.group(of: 12846).id == relaunched.main.id,
              "\(relaunched.group(of: 12846).name)")

        // Unfiling from the tile menu is the same move seen from the other side.
        let other = freshStore()
        let capsule = other.groups[1].id
        let second = WindowInfo.testInstance(id: 600, bundleID: "net.other", title: "Doc", pid: 91)
        other.windows = [second]
        other.noteWindowRefs(other.windows)
        other.add(600, to: capsule)
        other.saveNow()
        let unfiled = AppStore()
        unfiled.windows = [second]
        unfiled.noteWindowRefs(unfiled.windows)
        unfiled.remove(600, from: capsule)
        check("removing a window from a capsule tears up its claim too",
              unfiled.groups.first { $0.id == capsule }?.savedMembers.contains { $0.windowID == 600 } == false,
              "\(unfiled.groups.first { $0.id == capsule }?.savedMembers ?? [])")
    }

    /// A pinned application's icon holds its window's place across a close.
    ///
    /// Two rules meet badly. `pins(alongside:)` hides a pin while a window of its
    /// app is drawn in the capsule, and `runningLaunchers` suppresses the launcher
    /// for any app the capsule pins — so when the window closes, the launcher that
    /// would have held its slot is not drawn either. What comes back is the pin,
    /// and `applyManualOrder` has nowhere to put an unranked item but the end of
    /// the row.
    ///
    /// Measured on Spotify, pinned in Main with its window ranked at index 70 of
    /// 80: the red button sent the icon to the end of the capsule and reopening
    /// brought it back. Confirmed from the other side too — unpinning it stopped
    /// the jump, because the launcher was then free to take the slot.
    private static func pinnedAppKeepsItsWindowsPlace() {
        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            return check("Finder is running to stand in for a pinned app", false)
        }
        let pid = finder.processIdentifier
        let store = freshStore()
        guard let work = store.groups.first(where: { !$0.isMain })?.id else { return }
        // Off, or the capsule also draws a launcher for every windowless
        // application on the machine and the drawn index stops being a statement
        // about the pin.
        store.showRunningApps = false
        // The arrangement is built *before* the app is pinned, which is the
        // sequence that makes this reachable and the one the real capsule went
        // through. Seeding — by `add` or by `moveItem` — deliberately puts hidden
        // pins into an *empty* arrangement, so pinning first gives the pin a key
        // of its own and nothing can go wrong. Pin an app whose capsule already
        // has an arrangement and the pin never gets a key at all.
        let finderWindow = WindowInfo.testInstance(id: 960, bundleID: "com.apple.finder",
                                                   title: "Pinned app window", pid: pid)
        let others = (1...3).map {
            WindowInfo.testInstance(id: CGWindowID(970 + $0), bundleID: "com.other",
                                    title: "Other \($0)", pid: pid &+ 1)
        }
        store.windows = [others[0], finderWindow, others[1], others[2]]
        store.noteWindowRefs(store.windows)
        for window in store.windows { store.add(window.id, to: work) }

        // The pinned app's window has to sit in the *middle*: with it first, an
        // icon swept to the end of the row and an icon correctly held in place
        // are the same index, which is how an earlier version of this case passed
        // with the fix reverted.
        store.moveItem("w960", before: "w972", in: work)
        store.pinApp(bundleID: "com.apple.finder", in: work)
        check("Finder is pinned in the capsule",
              store.groups.first { $0.id == work }!.pinnedApps
                  .contains { $0.bundleID == "com.apple.finder" })

        store.sampleRunningApps(windowOwnerPIDs: [pid, pid &+ 1], force: true)
        store.updateLaunchers()

        check("the arrangement puts the pinned app's window second",
              store.order(in: work) == ["w971", "w960", "w972", "w973"],
              "\(store.order(in: work))")
        check("the pin has no key of its own, which is what makes this reachable",
              !store.order(in: work).contains("pcom.apple.finder"),
              "\(store.order(in: work))")

        let drawn = items(store, in: work)
        let openIndex = drawn.firstIndex { $0.appKeys.contains("bcom.apple.finder") }
        check("the pinned app's window is drawn in the middle of the row",
              openIndex == 1, "\(openIndex.map(String.init) ?? "absent") of \(drawn.count)")

        // The red button. The app keeps running, so its slot is kept.
        store.windows = others
        store.noteWindowRefs(store.windows)
        store.sampleRunningApps(windowOwnerPIDs: [pid &+ 1], force: true)
        store.updateLaunchers()

        let after = items(store, in: work)
        let closedIndex = after.firstIndex { $0.appKeys.contains("bcom.apple.finder") }
        check("a pinned app's icon still stands where its window did",
              closedIndex == openIndex,
              "was \(openIndex.map(String.init) ?? "absent"), now "
                + "\(closedIndex.map(String.init) ?? "absent") of \(after.count)")
    }

    /// A launcher must be minted on the tick its application loses its last
    /// window, not up to 1.5s later when `runningApps` is next sampled.
    ///
    /// The window tile leaves on the sweep that sees the window go, so any delay
    /// before the launcher replaces it is a hole in the row — every tile after it
    /// shifts left and then shifts back. Measured on Spotify at **1.9 seconds**
    /// in a 79-item Main. Nothing about that icon actually moved: it is the rest
    /// of the row moving into the hole and out again.
    ///
    /// This case must not pass `force:`, which every other launcher case does and
    /// which is exactly what hid the bug — forcing bypasses the rate limit under
    /// test. The last check asserts the limit is still there, so the fix cannot
    /// have been "sample every time". `launcherNeverStandsBesideALiveWindow` is
    /// the other half: reacting sooner must not mint a launcher beside a window.
    private static func launcherArrivesWithoutAGap() {
        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            check("Finder is running to stand in for a windowless app", false)
            return
        }
        let pid = finder.processIdentifier
        let store = freshStore()
        func windowless(_ store: AppStore) -> Bool {
            store.runningApps.windowless.contains { $0.pid == pid }
        }

        store.sampleRunningApps(windowOwnerPIDs: [pid])
        check("an app with a window is not windowless", !windowless(store))

        store.sampleRunningApps(windowOwnerPIDs: [])
        check("losing the last window is seen without waiting for the resample",
              windowless(store))

        store.sampleRunningApps(windowOwnerPIDs: [pid])
        check("gaining a window does not force a resample", windowless(store))
    }

    /// **A launcher and a live window of the same application are never on the
    /// strip together** — the rule stated in CLAUDE.md, asserted against the one
    /// reading that breaks it: a sweep that transiently reports the application
    /// owning no windows while `windows` still holds one.
    ///
    /// That reading is not hypothetical. Spotify blows the Accessibility budget
    /// constantly — dozens of `took NNNms on Accessibility` lines in a single
    /// session — and the same log records 279 such moments across Excel, Ice,
    /// Telegram and Word. Any change that makes launcher *creation* react faster
    /// to "this process owns nothing" has to survive it, and the version of
    /// the gap fix written first did not test this at all: it asserted the
    /// resample happened sooner and said nothing about what the resample then
    /// caused. It is the other half of `launcherArrivesWithoutAGap`, and any
    /// change to launcher timing has to clear both.
    ///
    /// The window is filed in a *named* capsule while the launcher's birthplace
    /// is Main, because that is the shape of the report — a duplicate across two
    /// capsules is invisible to any check that only looks at one.
    private static func launcherNeverStandsBesideALiveWindow() {
        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            check("Finder is running to stand in for a windowless app", false)
            return
        }
        let pid = finder.processIdentifier
        let store = freshStore()
        guard let work = store.groups.first(where: { !$0.isMain })?.id else { return }

        func launcherCapsules() -> [String] {
            store.groups
                .filter { items(store, in: $0.id).contains { $0.launcherBundleID == "com.apple.finder" } }
                .map(\.name)
        }

        let live = WindowInfo.testInstance(id: 951, bundleID: "com.apple.finder",
                                           title: "Live window", pid: pid)
        store.windows = [live]
        store.noteWindowRefs(store.windows)
        store.add(951, to: work)
        store.sampleRunningApps(windowOwnerPIDs: [pid], force: true)
        store.updateLaunchers()

        // Precondition, asserted rather than assumed: this project has shipped
        // green launcher tests that were measuring nothing.
        check("the window is filed and no launcher stands beside it",
              launcherCapsules().isEmpty, "\(launcherCapsules())")

        // The blip. `windows` is untouched — the window is still there and still
        // drawn — only the ownership reading is momentarily empty.
        store.sampleRunningApps(windowOwnerPIDs: [])
        store.updateLaunchers()
        check("a transient zero-window reading mints no launcher beside a live window",
              launcherCapsules().isEmpty, "\(launcherCapsules())")

        // And it must still be true once the reading settles back, so a launcher
        // minted during the blip cannot simply linger.
        store.sampleRunningApps(windowOwnerPIDs: [pid], force: true)
        store.updateLaunchers()
        check("no launcher survives the reading settling back",
              launcherCapsules().isEmpty, "\(launcherCapsules())")
    }

    /// A launcher holds the exact position its window had, Main included.
    ///
    /// Rule 1 says a launcher is born "holding that window's exact position in
    /// the row", and the slot it stands in for is read from the capsule's dead
    /// member ids — which Main does not have, because its membership is the
    /// complement of everyone else's. So a launcher in Main fell back to
    /// `p<bundleID>`, a key no arrangement holds, was unranked, and
    /// `applyManualOrder` swept it to the end of the capsule. Reported on
    /// Spotify: closing its window made the icon jump across Main, and opening
    /// one jumped it back — because `placeInArrangement` hands the arriving
    /// window the dead key the launcher itself could not use.
    ///
    /// Asserted with the closing window placed *first*, so a launcher that falls
    /// back to the end of the row is unmistakable, and in a named capsule
    /// alongside so the two paths cannot drift.
    /// The arrangement log has to name the key that actually moved.
    ///
    /// A diff is the sort of thing that passes review while reporting nothing
    /// useful: measured against absolute indices, one removal at the front of
    /// Main's 91-key row reads as ninety windows moving, and the line that says
    /// which window jumped is buried in it. That is the failure this asserts,
    /// not merely that a diff is produced.
    private static func orderDiffNamesWhatMoved() {
        let base = ["w1", "w2", "w3", "w4", "w5"]

        check("an unchanged arrangement logs nothing",
              AppStore.orderDiff(from: base, to: base) == nil)

        // A removal at the front shifts every key behind it. Only the removal is
        // the event; the shift is not.
        let removed = AppStore.orderDiff(from: base, to: ["w2", "w3", "w4", "w5"]) ?? ""
        check("a removal names only the key that went", removed == "-w1@0", removed)

        let added = AppStore.orderDiff(from: base, to: base + ["w9"]) ?? ""
        check("an arrival names only the key that arrived", added == "+w9@5", added)

        // The case this exists for: one key jumps the row and everything else
        // closes up behind it.
        let jumped = AppStore.orderDiff(from: base, to: ["w2", "w3", "w4", "w5", "w1"]) ?? ""
        check("a key that jumps the row is named on its own",
              jumped == "w1 0→4", jumped)

        // And it must not be quiet when a key moves without the row changing
        // length, which is exactly the sleep symptom being chased.
        let swapped = AppStore.orderDiff(from: ["w1", "w2", "w3"], to: ["w1", "w3", "w2"])
        check("a reorder with no arrivals or departures is still reported",
              swapped != nil, swapped ?? "nil")

        // The naming hook is what makes a line readable without the state file.
        let named = AppStore.orderDiff(from: base, to: ["w2", "w3", "w4", "w5"],
                                       naming: { $0 == "w1" ? "w1(net.whatsapp.WhatsApp)" : $0 }) ?? ""
        check("a key is logged with the application it names",
              named == "-w1(net.whatsapp.WhatsApp)@0", named)

        // A long row must not produce a line nobody reads.
        let wide = (0..<40).map { "w\($0)" }
        let emptied = AppStore.orderDiff(from: wide, to: []) ?? ""
        check("a very large change is truncated rather than dumped",
              emptied.contains("and 28 more"), emptied)
    }

    private static func launcherKeepsItsWindowsPlace() {
        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            return check("Finder is running to stand in for a closed-window app", false)
        }
        let pid = finder.processIdentifier

        func closeAndDraw(_ store: AppStore, in groupID: UUID,
                          keeping survivor: WindowInfo) -> [String] {
            store.windows = [survivor]
            store.noteWindowRefs(store.windows)
            store.sampleRunningApps(windowOwnerPIDs: [], force: true)
            store.updateLaunchers()
            return items(store, in: groupID).map(\.orderKey)
        }

        // Main. Finder leads the row and Zoom follows it.
        let store = freshStore()
        let mainID = store.main.id
        let leader = WindowInfo.testInstance(id: 950, bundleID: "com.apple.finder",
                                             title: "Downloads", pid: pid)
        let follower = WindowInfo.testInstance(id: 951, bundleID: "com.zoom",
                                               title: "Zoom", pid: 7)
        store.windows = [leader, follower]
        store.noteWindowRefs(store.windows)
        store.setOrder(["w950", "w951"], in: mainID)
        check("Main draws the two windows in the arrangement's order",
              items(store, in: mainID).map(\.orderKey) == ["w950", "w951"],
              "\(items(store, in: mainID).map(\.orderKey))")

        // `sampleRunningApps(windowOwnerPIDs: [])` declares every real running
        // application windowless, so Main draws a launcher for each of them and
        // they all rank at `p<bundleID>`. Only the head of the row is the
        // assertion — an unranked Finder launcher would key on `p` too and sit
        // among them at the end.
        let afterClose = closeAndDraw(store, in: mainID, keeping: follower)
        check("a launcher in Main stands where its window stood",
              Array(afterClose.prefix(2)) == ["w950", "w951"], "\(afterClose.prefix(3))")

        // And reopening puts the window back in that same slot, so nothing moves
        // across the close-and-open at all — which is the whole of the report.
        let reopened = WindowInfo.testInstance(id: 952, bundleID: "com.apple.finder",
                                               title: "Documents", pid: pid)
        store.endLaunchGraceForTesting()
        store.windows = [follower, reopened]
        store.noteWindowRefs(store.windows)
        store.focusedWindowID = 951
        store.settleFocusForTesting()
        store.captureNewWindows([952], focusHint: 951)
        store.sampleRunningApps(windowOwnerPIDs: [pid], force: true)
        store.updateLaunchers()
        let afterOpen = items(store, in: mainID).map(\.orderKey)
        check("and the reopened window takes that slot back",
              Array(afterOpen.prefix(2)) == ["w952", "w951"], "\(afterOpen.prefix(3))")

        // The named-capsule path, which reads `memberIDs` instead. Same rule,
        // and asserting it here is what stops the two answers drifting.
        let named = freshStore()
        guard named.groups.count >= 2 else { return check("a capsule exists", false) }
        let work = named.groups[1].id
        let head = WindowInfo.testInstance(id: 960, bundleID: "com.apple.finder",
                                           title: "Downloads", pid: pid)
        let tail = WindowInfo.testInstance(id: 961, bundleID: "com.zoom",
                                           title: "Zoom", pid: 7)
        named.windows = [head, tail]
        named.noteWindowRefs(named.windows)
        named.add(960, to: work)
        named.add(961, to: work)
        named.setOrder(["w960", "w961"], in: work)
        let namedAfter = closeAndDraw(named, in: work, keeping: tail)
        check("a launcher in a named capsule stands where its window stood",
              namedAfter == ["w960", "w961"], "\(namedAfter)")
    }

    /// Where a launcher is born when nothing closed during this session.
    ///
    /// Two answers, and the capsule differs. An application WindowDeck never saw
    /// with a window — already running with none when the strip started, or still
    /// drawing its first — falls back to Main, because Main is where anything
    /// nothing else claims belongs. A capsule holding an unmatched `savedMembers`
    /// reference *is* "this capsule holds a slot for an application whose window
    /// is gone", which is exactly what a launcher restored across a relaunch is,
    /// so that capsule takes it instead.
    ///
    /// Both then obey the same retraction rule, which is asserted here in the
    /// harder direction — the window opens in a capsule that is *not* the one
    /// holding the launcher. Standing still there is what drew Main a permanent
    /// phantom Slack beside its real window in Actelligent, and later drew
    /// Actelligent a permanent VS Code launcher beside four real windows in Main.
    private static func launcherWithNoSlotBehindIt() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a capsule exists", false) }
        let work = store.groups[1].id
        let mainID = store.main.id

        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            check("Finder is running to stand in for a windowless app", false)
            return
        }
        let pid = finder.processIdentifier

        func launcherCapsules(_ store: AppStore) -> [UUID] {
            store.groups
                .map(\.id)
                .filter { id in
                    items(store, in: id).contains { $0.launcherBundleID == "com.apple.finder" }
                }
        }
        func settle(_ store: AppStore, hasWindows: Bool) {
            store.sampleRunningApps(windowOwnerPIDs: hasWindows ? [pid] : [], force: true)
            store.updateLaunchers()
        }

        // Never seen with a window, and no capsule holds a slot for it: Main.
        settle(store, hasWindows: false)
        check("a windowless app WindowDeck never saw gets its launcher in Main",
              launcherCapsules(store) == [mainID], "\(launcherCapsules(store).count) capsule(s)")

        // Its first window opens in Work. Main was never holding a slot for it,
        // so Main must not go on drawing one beside Work's real window.
        let opened = WindowInfo.testInstance(id: 940, bundleID: "com.apple.finder",
                                             title: "First window", pid: pid)
        store.windows = [opened]
        store.noteWindowRefs(store.windows)
        store.add(940, to: work)
        settle(store, hasWindows: true)
        check("and it goes the moment the app has a window anywhere",
              launcherCapsules(store).isEmpty, "\(launcherCapsules(store))")

        // A capsule holding a saved reference for the app is holding a slot for
        // it — that is what a launcher restored across a relaunch *is* — so the
        // launcher is born there rather than in Main.
        let restored = freshStore()
        guard restored.groups.count >= 2 else { return check("a capsule exists", false) }
        let savedHome = restored.groups[1].id
        restored.groups[1].savedMembers = [MemberRef(bundleID: "com.apple.finder",
                                                     title: "Filed before the relaunch")]
        settle(restored, hasWindows: false)
        check("a capsule holding a saved slot takes the launcher, not Main",
              launcherCapsules(restored) == [savedHome], "\(launcherCapsules(restored))")

        // A window opening in Main is not that capsule reclaiming it, and it
        // retracts the launcher all the same: the application is no longer
        // running with nothing open, whichever capsule the window landed in.
        // This is the assertion that fails with the old rule restored.
        let elsewhere = WindowInfo.testInstance(id: 941, bundleID: "com.apple.finder",
                                                title: "Opened in Main", pid: pid)
        restored.windows = [elsewhere]
        restored.noteWindowRefs(restored.windows)
        settle(restored, hasWindows: true)
        check("a saved slot does not keep a launcher beside a live window",
              launcherCapsules(restored).isEmpty, "\(launcherCapsules(restored))")
    }

    /// The icon frame may overhang its tile, but the *ink* may never leave it.
    ///
    /// `preferredIconSize` is deliberately larger than `iconOnlyWidth` because a
    /// macOS icon carries ~15% transparent margin — measured across all 133 apps
    /// on this machine, alpha bounds are a median 0.844 of the frame and at most
    /// 0.898. The clamp multiplies by `inkHeadroom` so that ink stays inside the
    /// slot at every width. Nothing asserted this before, and it is precisely the
    /// invariant that decays into an overflow bug once someone raises the icon
    /// again without re-deriving the headroom.
    private static func iconInkStaysInsideItsTile() {
        // The widest ink ratio measured on this machine. Anything drawn wider
        // than this fraction of its frame would spill.
        let worstInk: CGFloat = 0.898
        check("the headroom is the inverse of the worst ink ratio",
              abs(DeckLayout.inkHeadroom * worstInk - 1) < 0.01,
              "\(DeckLayout.inkHeadroom * worstInk)")

        // Crowded enough to drive tiles well below their preferred width, so the
        // clamp — not the preferred size — is what governs, and at every scale the
        // setting allows.
        //
        // The scale matters here specifically. `preferredIconSize` scales and
        // `inkHeadroom` does not, because a ratio scaled is a scale applied twice;
        // and `hardMinimumWidth` deliberately does not scale, so at 1.6x the icon
        // is clamped by a floor that did not grow with it. That combination is
        // exactly where an overflow would appear, and nothing else asserts it.
        for scale in [DeckMetrics.minScale, DeckMetrics.defaultScale, DeckMetrics.maxScale] {
            let metrics = DeckMetrics(scale: scale)
            let tag = String(format: "%.2gx", Double(scale))
            for count in [1, 8, 30, 72] {
                let items = (0..<count).map { i in
                    DeckItem.window(WindowInfo.testInstance(id: CGWindowID(2000 + i),
                                                            bundleID: "com.app\(i)",
                                                            title: "Window \(i)",
                                                            pid: pid_t(i)))
                }
                let layout = DeckLayout.compute(items: items, pinnedCount: 0,
                                                titlesEnabled: true, maxWidth: 1240,
                                                metrics: metrics)
                let spill = layout.slots.filter { $0.iconSize * worstInk > $0.width + 0.01 }
                check("icon ink stays inside its tile, \(count) windows at \(tag)",
                      spill.isEmpty,
                      spill.first.map {
                          "icon \($0.iconSize) ink \($0.iconSize * worstInk) > width \($0.width)"
                      } ?? "")

                // The row itself must still fit. Growing the drawn image must not
                // have moved a single slot: this is the guarantee that separates it
                // from the documented "clamping a width up causes overflow" trap.
                check("the row still fits, \(count) windows at \(tag)",
                      layout.totalWidth <= 1240 + 0.01, "\(layout.totalWidth)")
            }
        }
    }

    /// A cluster draws one icon per window it holds, up to the cap, and fills its
    /// tile at every depth.
    ///
    /// Three separate faults, all in this one tile, and each is asserted here.
    ///
    /// It drew its icons at a flat `width * 0.42`, a number that predates
    /// `inkHeadroom` and was never re-derived when plain tiles moved to bounding
    /// their ink. A cluster is charged `clusterWidthUnits` — 1.4 tiles — so at
    /// 1.15x a 64.4pt tile drew 27pt icons whose stack spanned 40.5pt: three
    /// fifths of the width it was charged for was empty, which reads as a tiny
    /// icon rather than as a tile going to waste.
    ///
    /// Sizing to the no-spill ceiling instead is the opposite mistake: that
    /// ceiling is *defined* as the width at which the artwork touches the edge, so
    /// the stack ran into the tile's own border with 1.2pt of margin against a
    /// plain tile's 2.3pt. Hence a margin assertion rather than only an absence of
    /// overflow.
    ///
    /// And it always drew three icons, so the depth was a constant everything else
    /// was written against — a cluster of two was sized for an absent third and
    /// centred on a slot that was not there. Every check below therefore runs at
    /// every depth up to the cap.
    private static func clusterIconsFillTheirTile() {
        let worstInk: CGFloat = 0.898

        for scale in [DeckMetrics.minScale, DeckMetrics.defaultScale, DeckMetrics.maxScale] {
            let metrics = DeckMetrics(scale: scale)
            let tag = String(format: "%.2gx", Double(scale))

            for depth in 2...DeckLayout.clusterStackDepth {
                var sizes: [CGFloat] = []

                for count in [2, 8, 30] {
                    let label = "\(depth) of \(count) at \(tag)"
                    var items: [DeckItem] = (0..<count).map { i in
                        DeckItem.window(WindowInfo.testInstance(id: CGWindowID(3000 + i),
                                                                bundleID: "com.app\(i)",
                                                                title: "Window \(i)",
                                                                pid: pid_t(i)))
                    }
                    let members = (0..<depth).map { i in
                        WindowInfo.testInstance(id: CGWindowID(3900 + i),
                                                bundleID: "com.clustered\(i)",
                                                title: "Clustered \(i)",
                                                pid: pid_t(90 + i))
                    }
                    items.append(.cluster(WindowCluster(memberIDs: members.map(\.id)), members))

                    let layout = DeckLayout.compute(items: items, pinnedCount: 0,
                                                    titlesEnabled: true, maxWidth: 1240,
                                                    metrics: metrics)
                    guard let slot = layout.slots.last, slot.item.isCluster,
                          let plain = layout.slots.first(where: { !$0.item.isCluster }) else {
                        check("the cluster and a plain slot exist, \(label)", false)
                        continue
                    }
                    sizes.append(slot.iconSize)

                    check("the layout sizes a cluster for the icons it draws, \(label)",
                          DeckLayout.stackDepth(of: slot.item) == depth,
                          "\(DeckLayout.stackDepth(of: slot.item))")

                    // The step the tile will actually draw with, across and up.
                    // Everything below measures the stack the user sees, not a
                    // nominal one.
                    let step = DeckLayout.clusterStep(depth: depth, width: slot.width,
                                                      iconSize: slot.iconSize,
                                                      metrics: metrics)
                    let room = DeckLayout.clusterRoom(width: slot.width, metrics: metrics)
                    let band = metrics.tileHeight - metrics.dotClearance

                    // The step keeps its length however it is split between the
                    // axes: that is what holds each icon's exposed corner at the
                    // same fraction of itself at every depth. Slack in one
                    // direction is spent, not lost, so it may only ever be longer.
                    let travel = (step.width * step.width + step.height * step.height)
                        .squareRoot()
                    let wanted = slot.iconSize * DeckLayout.clusterOverlapStep
                    check("the drawn step never closes below the intended overlap, \(label)",
                          depth == 1 || travel >= wanted - 0.02,
                          "travelled \(travel) of \(wanted)")

                    // Nor climbs further than the width fell short by. The rise is
                    // there to make the step up to length, not to spend slack: an
                    // icon held down by the plain-tile ceiling has vertical room it
                    // does not need, and taking it drew a crowded pair at 1.6x with
                    // a 29pt rise between two icons, fanned halfway up the tile.
                    check("a cluster's stack climbs only as far as it must, \(label)",
                          travel <= max(wanted, step.width) + 0.02,
                          "travelled \(travel), width alone gave \(step.width)")
                    check("a cluster's stack stays flat when the width suffices, \(label)",
                          step.width < wanted - 0.02 || step.height == 0,
                          "rose \(step.height) with \(step.width) across")

                    // Nor leans steeper than the cap, at any depth. Left to find
                    // its own angle the fan steepens as it deepens — 16° at three
                    // members against 28° at six — which is both hard to read as a
                    // row of icons and inconsistent between two clusters on the
                    // same row.
                    check("a cluster's stack never leans past its slope, \(label)",
                          step.height <= step.width * DeckLayout.clusterRiseSlope + 0.02,
                          "rose \(step.height) over \(step.width)")

                    // Worst-case ink of every icon on the machine, still inside the
                    // tile — in *both* directions now. This is the guarantee; the
                    // margin below is the look.
                    let widest = DeckLayout.clusterSpan(depth: depth, iconSize: slot.iconSize,
                                                        ink: worstInk, step: step.width)
                    check("a cluster's stack stays inside its tile, \(label)",
                          widest <= slot.width + 0.01,
                          "span \(widest) > width \(slot.width)")
                    let tallest = DeckLayout.clusterSpan(depth: depth, iconSize: slot.iconSize,
                                                         ink: worstInk, step: step.height)
                    check("a cluster's stack stays inside the icon band, \(label)",
                          tallest <= band + 0.01, "\(tallest) > \(band)")

                    // And typically it leaves the same margin a plain icon does,
                    // rather than merely not spilling. This is the assertion the
                    // ceiling-sized version fails.
                    let typical = DeckLayout.clusterSpan(depth: depth, iconSize: slot.iconSize,
                                                         ink: DeckLayout.medianInk,
                                                         step: step.width)
                    check("a cluster's stack keeps a plain tile's margin, \(label)",
                          typical <= room.width + 0.01,
                          "fills \(typical) of \(slot.width), allowed \(room.width)")
                    // Nor is it adrift in a tile far larger than it, which is the
                    // fault that started this. The tile is charged 1.4 entries at
                    // every depth, so at every depth it has to be filled.
                    check("a cluster's stack is not adrift in its tile, \(label)",
                          typical >= room.width - 0.5,
                          "fills only \(typical) of an allowed \(room.width)")

                    check("the row still fits with a cluster in it, \(label)",
                          layout.totalWidth <= 1240 + 0.01, "\(layout.totalWidth)")

                    // Never visibly larger than a plain icon: several windows
                    // behind one icon may match its neighbours, not outgrow them.
                    //
                    // The half-point tolerance is real, not slack for a rounding
                    // error. A crowded plain tile is bounded by *worst-case* ink
                    // and a cluster by the *median*, so where both bind the two
                    // land a tenth of a point apart and which is nominally larger
                    // is a property of the two ratios rather than of the design.
                    check("a cluster's icons are never visibly larger than a plain one, \(label)",
                          slot.iconSize <= plain.iconSize + 0.5,
                          "cluster \(slot.iconSize) against plain \(plain.iconSize)")
                }

                // Deeper stacks draw smaller icons, at a fixed tile and a fixed
                // overlap. That is the whole shape of the rule: the tile cannot
                // grow and the separation is held constant, so the icon is what
                // gives — and asserting it here is what stops a future change
                // quietly buying icon size back out of the overlap instead.
                if depth > 2, let widest = sizes.first, let previous = deeperClusterSizes[depth - 1] {
                    check("a deeper cluster draws smaller icons at \(tag)",
                          widest < previous - 0.01, "\(widest) against \(previous)")
                }
                deeperClusterSizes[depth] = sizes.first
            }
            deeperClusterSizes.removeAll()
        }
    }

    /// The uncrowded cluster icon size at each depth, so the next depth can be
    /// compared against it.
    private static var deeperClusterSizes: [Int: CGFloat] = [:]

    /// A window raised by its own application activating is not a statement about
    /// where the user is working.
    ///
    /// Opening a document activates its application, which brings that
    /// application's *existing* window forward — so for a few tens of
    /// milliseconds the focused window is that one rather than the one being
    /// worked in, and the document was filed into whichever capsule held it.
    /// Measured at 32ms (137 MB file) and 48ms (18 KB): the gap does not grow
    /// with the document, because the window exists before its contents are read.
    private static func activationRaiseIsNotIntent() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two capsules exist", false) }
        let work = store.groups[1].id
        store.endLaunchGraceForTesting()

        let inMain = WindowInfo.testInstance(id: 500, bundleID: "com.reader",
                                             title: "Reading", pid: 1)
        let inWork = WindowInfo.testInstance(id: 501, bundleID: "com.editor",
                                             title: "Spreadsheet", pid: 2)
        store.windows = [inMain, inWork]
        store.noteWindowRefs(store.windows)
        store.add(501, to: work)

        // Working in Main, settled.
        store.focusedWindowID = 500
        store.settleFocusForTesting()
        check("the fixture is working in Main", store.captureTarget(focusHint: 500) == store.main.id)

        // The document's application activates and raises its Work window. No
        // settling: this focus is milliseconds old, which is the whole signal.
        store.focusedWindowID = 501
        check("a just-raised window does not capture the new document",
              store.captureTarget(focusHint: 501) == store.main.id,
              "\(store.groups.first { $0.id == store.captureTarget(focusHint: 501) }?.name ?? "?")")

        // The same focus, once it has stood for a moment, is a real answer —
        // otherwise clicking into a capsule could never take effect.
        store.settleFocusForTesting()
        check("the same window does capture once focus has settled",
              store.captureTarget(focusHint: 501) == work)
    }

    /// The active capsule is a live answer, not one frozen when focus landed.
    private static func activeCapsuleTracking() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two capsules exist", false) }
        let work = store.groups[1].id
        let study = store.groups[2].id

        let window = WindowInfo.testInstance(id: 940, bundleID: "com.editor",
                                             title: "Doc", pid: 7)
        store.windows = [window]
        store.noteWindowRefs(store.windows)
        store.add(940, to: work)
        store.focusedWindowID = 940
        store.settleFocusForTesting()
        check("the capsule of the focused window is active", store.activeGroupID == work)

        // Move it. The stored answer used to be a group id resolved when focus
        // landed, so it still named Work — and clicking the desktop sent the ring,
        // and the next window, back to a capsule the window had left.
        store.add(940, to: study)
        store.windows = []
        store.noteWindowRefs([])
        check("the last capsule worked in follows the window that moved",
              store.activeGroupID == study, "\(store.groups.first { $0.id == store.activeGroupID }?.name ?? "?")")

        // Clicking a launcher inside a capsule makes that capsule active, which is
        // what makes "the window opens in Work" true without an exception in the
        // placement rule.
        store.windows = [window]
        store.noteWindowRefs(store.windows)
        store.focusedWindowID = 940
        store.settleFocusForTesting()
        store.noteWorkingIn(work)
        check("clicking a capsule's launcher makes it active", store.activeGroupID == work)
        check("and a window opened after that click lands there",
              store.captureTarget(focusHint: 940) == work)
    }

    private static func launcherIsUniqueAndStaysPut() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two capsules exist", false) }
        let work = store.groups[1].id
        let study = store.groups[2].id
        let mainID = store.main.id

        // A genuinely running, Dock-worthy application: the candidate list is
        // filtered on `activationPolicy == .regular` and cannot be faked.
        guard let finder = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            check("Finder is running to stand in for a closed-window app", false)
            return
        }
        let pid = finder.processIdentifier

        func launcherCapsules() -> [UUID] {
            store.groups
                .map(\.id)
                .filter { id in
                    items(store, in: id).contains { $0.launcherBundleID == "com.apple.finder" }
                }
        }
        func settle(hasWindows: Bool) {
            store.sampleRunningApps(windowOwnerPIDs: hasWindows ? [pid] : [], force: true)
            store.updateLaunchers()
        }

        let inWork = WindowInfo.testInstance(id: 910, bundleID: "com.apple.finder",
                                             title: "Work doc", pid: pid)
        let inMain = WindowInfo.testInstance(id: 911, bundleID: "com.apple.finder",
                                             title: "Main doc", pid: pid)
        store.windows = [inWork, inMain]
        store.noteWindowRefs(store.windows)
        store.add(910, to: work)
        check("the fixture really is split across two capsules",
              store.isMember(910, of: work) && !store.isMember(911, of: work))
        settle(hasWindows: true)
        check("no launcher while the application still has a window",
              launcherCapsules().isEmpty, "\(launcherCapsules().count)")

        // Close Work's. Main's window survives, so the application is still alive
        // on the strip and *nothing* appears — Work simply has no Finder on it.
        store.windows = [inMain]
        store.noteWindowRefs(store.windows)
        settle(hasWindows: true)
        check("closing one window while another lives creates no launcher",
              launcherCapsules().isEmpty, "\(launcherCapsules().count)")

        // Close the last one. Main held it, so Main gets the launcher — not Work,
        // which held a Finder window earlier and lost it first.
        store.windows = []
        settle(hasWindows: false)
        check("the launcher is born where the last window lived",
              launcherCapsules() == [mainID], "\(launcherCapsules().count) capsule(s)")

        // It stands still while the application stays windowless: nothing about
        // repeated refreshes may migrate it to another capsule.
        settle(hasWindows: false)
        settle(hasWindows: false)
        check("a windowless application's launcher does not migrate",
              launcherCapsules() == [mainID], "\(launcherCapsules().count) capsule(s)")

        // A window opening *anywhere* retracts it, and this is the case that was
        // reported: VS Code relaunched, the new process sat windowless for eleven
        // seconds while it drew its first window, inherited the departed
        // process's capsule — the launcher was born in Actelligent — and then
        // opened four windows in Main. The old rule kept the launcher in
        // Actelligent for the rest of the session, so the strip drew a launcher
        // for an application with four live windows on it.
        let inStudy = WindowInfo.testInstance(id: 912, bundleID: "com.apple.finder",
                                              title: "Study doc", pid: pid)
        store.windows = [inStudy]
        store.noteWindowRefs(store.windows)
        store.add(912, to: study)
        settle(hasWindows: true)
        check("a window opening elsewhere retracts the launcher",
              launcherCapsules().isEmpty, "\(launcherCapsules().count) capsule(s)")

        // Unique: closing that one leaves Study as the capsule whose window of it
        // survived longest, so the single launcher is born there — one capsule,
        // never two.
        store.windows = []
        settle(hasWindows: false)
        check("the one launcher is reborn where the last window closed",
              launcherCapsules() == [study], "\(launcherCapsules().count) capsule(s)")

        // And a window back in Main takes it away again, from a capsule that is
        // not the one holding it.
        let backInMain = WindowInfo.testInstance(id: 913, bundleID: "com.apple.finder",
                                                 title: "Main again", pid: pid)
        store.windows = [backInMain]
        store.noteWindowRefs(store.windows)
        settle(hasWindows: true)
        check("the launcher goes when the application has a window again",
              launcherCapsules().isEmpty, "\(launcherCapsules().count)")
    }

    /// Two copies of one application installed side by side are two Dock icons,
    /// and must be two launchers.
    ///
    /// Measured on this machine: `/Applications/Slack.app` running as pid 98963
    /// and `/Applications/Slack 2.app` as pid 824, both reporting the bundle id
    /// `com.tinyspeck.slackmacgap`. Every launcher was keyed by bundle id — a
    /// `Set<String>` for the candidates and `"r\(bundleID)"` for the item — so the
    /// two collapsed into one, and the copy whose window had been closed was
    /// suppressed by the *other* copy's window. Reported as "2 in the Dock, 1 in
    /// WindowDeck", and isolated by closing one with the red button.
    ///
    /// Identity is the half worth guarding here: two views sharing one id is what
    /// once rendered the switcher rotated with two tiles highlighted at once, so
    /// a bundle id can never be a launcher's identity again.
    ///
    /// The candidate list itself is built from `NSWorkspace` and cannot be
    /// fabricated, so this asserts the rule rather than the sampling.
    private static func twoInstancesOfOneApp() {
        let app = PinnedApp(bundleID: "com.example.twin", name: "Twin")
        let first = AppStore.AppInstance(
            pid: 4242, bundleID: "com.example.twin", name: "Twin",
            url: URL(fileURLWithPath: "/Applications/Twin.app"))
        let second = AppStore.AppInstance(
            pid: 4243, bundleID: "com.example.twin", name: "Twin 2",
            url: URL(fileURLWithPath: "/Applications/Twin 2.app"))

        let a = DeckItem.running(app, placeholderFor: nil, instance: first)
        let b = DeckItem.running(app, placeholderFor: nil, instance: second)
        check("two processes of one application are two identities", a.id != b.id,
              "\(a.id) vs \(b.id)")
        check("and each identity names its own process",
              a.id.contains("4242") && b.id.contains("4243"), "\(a.id) / \(b.id)")

        // The same process twice is the same thing, or the row would grow a
        // duplicate every time the sample was rebuilt.
        let again = DeckItem.running(app, placeholderFor: nil, instance: first)
        check("the same process is one identity", a.id == again.id)

        // Each launcher opens the copy it stands for. Resolving through the
        // bundle id instead hands both to whichever copy LaunchServices prefers.
        check("each instance carries its own copy on disk",
              first.url != second.url
              && second.url?.path.contains("Twin 2") == true)
    }

    // MARK: - Cycling

    /// Builds a group holding four windows across two apps, focused on the
    /// second, with a known manual arrangement and a known focus history.
    private static func cyclingFixture() -> (AppStore, UUID, [WindowInfo])? {
        let store = freshStore()
        guard store.groups.count >= 2 else { check("a group exists", false); return nil }
        let group = store.groups[1].id

        let a = WindowInfo.testInstance(id: 10, bundleID: "com.browser", title: "A", pid: 1)
        let b = WindowInfo.testInstance(id: 11, bundleID: "com.browser", title: "B", pid: 1)
        let c = WindowInfo.testInstance(id: 12, bundleID: "com.browser", title: "C", pid: 1)
        let d = WindowInfo.testInstance(id: 13, bundleID: "com.editor", title: "D", pid: 2)
        store.windows = [a, b, c, d]
        store.noteWindowRefs([a, b, c, d])
        for id in [10, 11, 12, 13] { store.add(CGWindowID(id), to: group) }
        store.setOrder(["w10", "w11", "w12", "w13"], in: group)

        // Focus history: 12 first, then 10, then 11 — so most-recently-used is
        // 11, 10, 12 and is deliberately *not* the strip order.
        store.focusedWindowID = 12
        store.settleFocusForTesting()
        store.focusedWindowID = 10
        store.settleFocusForTesting()
        store.focusedWindowID = 11
        store.settleFocusForTesting()
        return (store, group, [a, b, c, d])
    }

    /// Most-recently-used order, which is what the switcher has always done.
    /// Pinned here because it had no coverage at all before the fixed-order
    /// setting was added, and a change to one mode must not quietly alter the
    /// other.
    private static func cyclingByRecency() {
        guard let (store, _, _) = cyclingFixture() else { return }
        store.cycleOrder = .recentlyUsed

        let candidates = store.cycleCandidates(appOnly: false)
        check("recency lists every window in the group", candidates.count == 4)
        check("the current window leads", candidates.first?.id == 11, "\(candidates.map(\.id))")
        check("then the rest by recency",
              candidates.map(\.id) == [11, 10, 12, 13], "\(candidates.map(\.id))")

        check("a tap lands on the second entry",
              store.cycleStartIndex(candidates, reversed: false) == 1)
        check("shift-tap lands on the last",
              store.cycleStartIndex(candidates, reversed: true) == 3)
        check("a lone candidate has nowhere to go",
              store.cycleStartIndex([candidates[0]], reversed: false) == 0)
    }

    /// Strip order: positions must not move between opens, which is the whole
    /// request.
    private static func cyclingByStripOrder() {
        guard let (store, group, _) = cyclingFixture() else { return }
        store.cycleOrder = .stripOrder

        let first = store.cycleCandidates(appOnly: false)
        check("strip order follows the manual arrangement",
              first.map(\.id) == [10, 11, 12, 13], "\(first.map(\.id))")

        // The property that matters: focus moves, the list does not. In
        // most-recently-used order this same sequence reorders the array.
        store.focusedWindowID = 13
        store.settleFocusForTesting()
        let second = store.cycleCandidates(appOnly: false)
        check("the order is unchanged after focus moves",
              second.map(\.id) == first.map(\.id), "\(second.map(\.id))")

        // Rearranging the strip rearranges the switcher — the answer to "I should
        // be able to rearrange it" without any new interface.
        store.moveItem("w12", before: "w10", in: group)
        check("dragging a tile in the strip reorders the switcher",
              store.cycleCandidates(appOnly: false).map(\.id) == [12, 10, 11, 13],
              "\(store.cycleCandidates(appOnly: false).map(\.id))")
    }

    /// The app-only cycler's two orders are two independently bindable
    /// shortcuts now, not one key plus the "Order" setting — so
    /// `cycleCandidates`/`cycleStartIndex` must answer to an order passed
    /// explicitly, on demand, regardless of what `cycleOrder` is set to. This
    /// is what lets `SwitcherController` hardcode an order per action (see
    /// `ShortcutAction`'s doc comment) instead of both cyclers reading the
    /// same stored setting.
    private static func cycleOrderCanBeOverriddenPerCall() {
        guard let (store, _, _) = cyclingFixture() else { return }

        // The stored setting says one thing; every call below asks for the
        // opposite explicitly and must get it regardless.
        store.cycleOrder = .recentlyUsed

        let strip = store.cycleCandidates(appOnly: false, order: .stripOrder)
        check("an explicit strip order wins over a recentlyUsed setting",
              strip.map(\.id) == [10, 11, 12, 13], "\(strip.map(\.id))")
        check("and the current window is not hoisted, per strip order's own rule",
              strip.first?.id == 10, "\(strip.map(\.id))")

        store.cycleOrder = .stripOrder
        let recent = store.cycleCandidates(appOnly: false, order: .recentlyUsed)
        check("an explicit recentlyUsed order wins over a stripOrder setting",
              recent.map(\.id) == [11, 10, 12, 13], "\(recent.map(\.id))")
        check("and the current window is hoisted, per recentlyUsed's own rule",
              recent.first?.id == 11, "\(recent.map(\.id))")

        // Omitting the argument must still fall back to the stored setting —
        // that is what `cycleGroupWindows` (⌃`) continues to rely on.
        check("omitting the argument still reads the stored setting",
              store.cycleCandidates(appOnly: false).map(\.id) == strip.map(\.id))

        check("cycleStartIndex answers the same way: explicit order over the setting",
              store.cycleStartIndex(recent, reversed: false, order: .recentlyUsed) == 1,
              "expected the recentlyUsed hoist rule despite cycleOrder == .stripOrder")
    }

    /// The four window-cycling actions must be distinguishable everywhere they
    /// are keyed by identity: `Settings` renders them with
    /// `ForEach(id: \.storageKey)` (the two-identities-on-one-view trap if two
    /// ever collided), and `[String: Shortcut]` persistence is keyed by the
    /// same string.
    private static func windowCycleActionStorageKeysAreDistinct() {
        let actions: [ShortcutAction] = [
            .cycleGroupWindows, .cycleAppWindows, .cycleAppWindowsInOrder, .cycleEntries
        ]
        let keys = Set(actions.map(\.storageKey))
        check("every window-cycling action has its own storage key",
              keys.count == actions.count, "\(actions.map(\.storageKey))")
        for action in actions {
            check("'\(action.storageKey)' round-trips through from(storageKey:)",
                  ShortcutAction.from(storageKey: action.storageKey) == action)
        }
        // Ships unbound, same as the app cycler it sits beside — no seed
        // marker is needed because there is no default to resurrect.
        check("the new action has no default binding",
              AppStore.defaultShortcuts()[.cycleAppWindowsInOrder] == nil)
    }

    /// Two shortcuts for the app cycler must coexist — that is the entire
    /// point of splitting one key plus a setting into two keys.
    private static func bothAppCyclersBindSimultaneously() {
        let store = freshStore()
        let mru = Shortcut(keyCode: 50, carbonModifiers: UInt32(cmdKey))
        let strip = Shortcut(keyCode: 50, carbonModifiers: UInt32(cmdKey | optionKey))
        check("precondition: the two combinations differ", mru != strip)

        store.setShortcut(mru, for: .cycleAppWindows)
        store.setShortcut(strip, for: .cycleAppWindowsInOrder)
        check("both bindings are present at once",
              store.shortcuts[.cycleAppWindows] == mru
              && store.shortcuts[.cycleAppWindowsInOrder] == strip,
              "\(store.shortcuts)")

        // The existing one-combination-one-action rule still applies across
        // the pair: reusing a combination evicts whichever action held it.
        store.setShortcut(mru, for: .cycleAppWindowsInOrder)
        check("assigning one's combination to the other evicts the first",
              store.shortcuts[.cycleAppWindows] == nil
              && store.shortcuts[.cycleAppWindowsInOrder] == mru,
              "\(store.shortcuts)")
    }

    /// Where the first tap lands in a fixed order: the neighbour of where you
    /// stand, not a fixed index.
    private static func cyclingStartIndex() {
        guard let (store, _, _) = cyclingFixture() else { return }
        store.cycleOrder = .stripOrder
        let candidates = store.cycleCandidates(appOnly: false)   // [10, 11, 12, 13]

        store.focusedWindowID = 11
        store.settleFocusForTesting()
        check("a tap moves one along from where you are",
              store.cycleStartIndex(candidates, reversed: false) == 2)
        check("shift-tap moves one back",
              store.cycleStartIndex(candidates, reversed: true) == 0)

        // Wrapping, at both ends.
        store.focusedWindowID = 13
        store.settleFocusForTesting()
        check("a tap from the last entry wraps to the first",
              store.cycleStartIndex(candidates, reversed: false) == 0)
        store.focusedWindowID = 10
        store.settleFocusForTesting()
        check("shift-tap from the first wraps to the last",
              store.cycleStartIndex(candidates, reversed: true) == 3)

        // Cycling *into* a group you are not standing in has no current position.
        store.focusedWindowID = 999
        store.settleFocusForTesting()
        check("with no position in the list it starts at the near end",
              store.cycleStartIndex(candidates, reversed: false) == 0)
    }

    /// The strip's default order must be a **function of the window set**, not
    /// of the z-order the Accessibility pass happened to report.
    ///
    /// Two windows of one application with the *same* title tie on app name and
    /// title, and `sorted(by:)` is not documented as stable — so before the id
    /// tiebreak the pair came out in `kAXWindowsAttribute` order, which is
    /// front-to-back. Raising either one swapped them, and strip-order ⌘`
    /// (which lands on the neighbour of where you stand) ping-ponged between
    /// the two for ever with the rest of the capsule unreachable.
    ///
    /// Asserted by feeding one set in two different orders: the same input in a
    /// different sequence is exactly what a raise produces.
    /// Accessibility describes only the Space that is on screen, so a window
    /// one Desktop away is omitted exactly as a closed one is. The sweep carries
    /// it; the whole question is what it must refuse to carry.
    private static func windowsElsewhereSurviveTheSweep() {
        let here = WindowInfo.testInstance(id: 10, bundleID: "com.browser",
                                           title: "Docs", pid: 1)
        let elsewhere = WindowInfo.testInstance(id: 27458, bundleID: "com.browser",
                                                title: "ChatGPT", pid: 1)
        let held = [here, elsewhere]

        // The reported case: standing on the Desktop, Accessibility offers only
        // the Desktop window and says nothing about the fullscreen Space.
        let carried = AXSweeper.carried(described: [here], held: held,
                                        live: [10, 27458], onActiveSpaces: [10])
        check("a window on another Space is carried rather than treated as closed",
              carried.map(\.id) == [27458], "\(carried.map(\.id))")

        // The trap on the other side. An application that closed its last window
        // with the red button keeps layer-0 windows in the server's list, so
        // `live` alone would put those ghosts back on the strip. Such a window is
        // on the Space being looked at, which is what tells them apart.
        let ghost = AXSweeper.carried(described: [here], held: held,
                                      live: [10, 27458], onActiveSpaces: [10, 27458])
        check("a window on the Space in front of you is not carried",
              ghost.isEmpty, "\(ghost.map(\.id))")

        // Genuinely gone: the window server has let go of the id.
        let closed = AXSweeper.carried(described: [here], held: held,
                                       live: [10], onActiveSpaces: [10])
        check("a window the window server has dropped is not carried",
              closed.isEmpty, "\(closed.map(\.id))")

        // Never a duplicate of something Accessibility did describe.
        let both = AXSweeper.carried(described: [here, elsewhere], held: held,
                                     live: [10, 27458], onActiveSpaces: [10])
        check("a window Accessibility described is not carried on top of itself",
              both.isEmpty, "\(both.map(\.id))")

        // The mirror of the reported case, which is the half that empties the
        // whole strip: standing *in* the fullscreen Space, every other
        // application answers with no windows at all.
        let inFullscreen = AXSweeper.carried(described: [], held: held,
                                             live: [10, 27458], onActiveSpaces: [27458])
        check("an application reporting nothing keeps the windows it has elsewhere",
              inFullscreen.map(\.id) == [10], "\(inFullscreen.map(\.id))")

        // Nothing seen before, nothing to carry — the cold-start case.
        check("an application with no history carries nothing",
              AXSweeper.carried(described: [here], held: [],
                                live: [10, 27458], onActiveSpaces: [10]).isEmpty)
    }

    private static func sweepOrderIsTotal() {
        let twinA = WindowInfo.testInstance(id: 99, bundleID: "com.browser",
                                            title: "CV Optimization Review", pid: 1)
        let twinB = WindowInfo.testInstance(id: 3750, bundleID: "com.browser",
                                            title: "CV Optimization Review", pid: 1)
        let other = WindowInfo.testInstance(id: 3901, bundleID: "com.browser",
                                            title: "My Messages", pid: 1)

        check("same-titled windows really do tie on the first two keys",
              twinA.appName == twinB.appName && twinA.displayTitle == twinB.displayTitle)

        let front = AXSweeper.sorted([twinA, twinB, other]).map(\.id)
        let back = AXSweeper.sorted([twinB, twinA, other]).map(\.id)
        check("the order does not depend on which twin was reported first",
              front == back, "\(front) vs \(back)")
        check("the twins are ordered by window id", front == [99, 3750, 3901], "\(front)")

        // The consequence, end to end: strip-order cycling must walk the whole
        // capsule rather than bouncing between the twins. Standing on one twin
        // and stepping repeatedly has to reach every window.
        let store = freshStore()
        guard store.groups.count >= 2 else { check("a group exists", false); return }
        let group = store.groups[1].id
        let windows = AXSweeper.sorted([twinA, twinB, other])
        store.windows = windows
        store.noteWindowRefs(windows)
        for window in windows { store.add(window.id, to: group) }
        // Stacked, which is the reported configuration and the one that matters:
        // `stackApp` takes its members' own order keys away, so the windows are
        // unranked and `applyManualOrder` lays them out in the order the sweep
        // handed over. With them individually ranked the arrangement pins them
        // and no z-order churn can be seen at all — which is exactly how a
        // fixture here passes while asserting nothing.
        store.stackApp(bundleID: "com.browser", in: group)
        check("stacking leaves the windows unranked",
              !store.groups.contains { $0.id == group && $0.order.contains("w99") })

        store.cycleOrder = .stripOrder
        store.focusedWindowID = twinA.id
        store.settleFocusForTesting()

        var visited: [CGWindowID] = [twinA.id]
        for _ in 0..<2 {
            let candidates = store.cycleCandidates(appOnly: true)
            let next = candidates[store.cycleStartIndex(candidates, reversed: false)]
            store.focusedWindowID = next.id
            store.settleFocusForTesting()
            visited.append(next.id)
            // The raise, modelled: `kAXWindowsAttribute` is front-to-back, so the
            // window just raised is the one its application reports first on the
            // next sweep. Feeding that back through the sort is the whole point —
            // without the id tiebreak it is what swapped the twins, and a fixture
            // that sorted once would pass with the fix reverted.
            let raised = store.windows.filter { $0.id == next.id }
                + store.windows.filter { $0.id != next.id }
            store.windows = AXSweeper.sorted(raised)
        }
        check("stepping twice from a twin reaches all three windows",
              Set(visited).count == 3, "\(visited)")
    }

    /// App-scoped cycling and whether it leaves the group.
    ///
    /// Both sides are asserted: a test that only covered the new mode would pass
    /// with the old branch deleted, which is the mistake the frame-matching test
    /// made once already.
    private static func cyclingAppScope() {
        guard let (store, group, _) = cyclingFixture() else { return }
        store.cycleOrder = .stripOrder

        // Standing inside the group: its windows of this app, either way.
        store.focusedWindowID = 11
        store.settleFocusForTesting()
        store.appCycleStaysInGroup = true
        check("in the group, app cycling is the group's windows of that app",
              store.cycleCandidates(appOnly: true).map(\.id) == [10, 11, 12],
              "\(store.cycleCandidates(appOnly: true).map(\.id))")

        // The same app with a window in Main and nothing else there. The capsule
        // holds exactly one window of it, which is the only case the setting
        // still decides: stay put, or roam to every window the app has open.
        let outside = WindowInfo.testInstance(id: 14, bundleID: "com.browser",
                                              title: "In Main", pid: 1)
        store.windows = store.windows + [outside]
        store.noteWindowRefs(store.windows)
        store.focusedWindowID = 14
        store.settleFocusForTesting()

        store.appCycleStaysInGroup = true
        check("staying put offers only the capsule's one window",
              store.cycleCandidates(appOnly: true).map(\.id) == [14],
              "\(store.cycleCandidates(appOnly: true).map(\.id))")

        store.appCycleStaysInGroup = false
        check("otherwise it falls back to every window of the app",
              store.cycleCandidates(appOnly: true).map(\.id).sorted() == [10, 11, 12, 14],
              "\(store.cycleCandidates(appOnly: true).map(\.id))")

        // With more than one of the app here, the setting must make no
        // difference at all — the capsule is the scope either way.
        store.focusedWindowID = 11
        store.settleFocusForTesting()
        check("a capsule with several of the app ignores the setting",
              store.cycleCandidates(appOnly: true).map(\.id) == [10, 11, 12],
              "\(store.cycleCandidates(appOnly: true).map(\.id))")

        // Standing in a window whose app has nothing else open: one candidate,
        // not a crash and not everything.
        store.appCycleStaysInGroup = true
        let lonely = WindowInfo.testInstance(id: 15, bundleID: "com.other", title: "L", pid: 9)
        store.windows = store.windows + [lonely]
        store.noteWindowRefs(store.windows)
        store.focusedWindowID = 15
        store.settleFocusForTesting()
        check("an app with one window offers just that window",
              store.cycleCandidates(appOnly: true).map(\.id) == [15],
              "\(store.cycleCandidates(appOnly: true).map(\.id))")
    }

    /// The reported scenario, exactly: one application's windows split across two
    /// capsules, cycling from inside one of them.
    ///
    /// Distinct from `cyclingAppScope`, where the windows outside the group
    /// belonged to no group at all. Here the others are filed in a *different*
    /// capsule, which is the arrangement the whole app exists for — and the one
    /// place a scoping mistake would be least visible, since every candidate is a
    /// legitimate window of the right application.
    private static func cyclingAcrossTwoGroups() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let work = store.groups[1].id
        let other = store.groups[2].id

        // Four VS Code windows in Work, three in the other capsule, plus one
        // window of a different app in Work so "everything in Work" is not the
        // answer, and two more left in Main.
        var all: [WindowInfo] = []
        for id in 20...23 { all.append(.testInstance(id: CGWindowID(id), bundleID: "com.vscode",
                                                     title: "Work \(id)", pid: 5)) }
        for id in 30...32 { all.append(.testInstance(id: CGWindowID(id), bundleID: "com.vscode",
                                                     title: "Other \(id)", pid: 5)) }
        all.append(.testInstance(id: 40, bundleID: "com.terminal", title: "Term", pid: 6))
        all.append(.testInstance(id: 41, bundleID: "com.vscode", title: "Loose", pid: 5))
        store.windows = all
        store.noteWindowRefs(all)
        for id in 20...23 { store.add(CGWindowID(id), to: work) }
        for id in 30...32 { store.add(CGWindowID(id), to: other) }
        store.add(40, to: work)

        store.focusedWindowID = 21
        store.settleFocusForTesting()
        store.cycleOrder = .stripOrder

        let candidates = store.cycleCandidates(appOnly: true)
        check("cycling this app in Work offers only Work's four windows",
              candidates.map(\.id) == [20, 21, 22, 23], "\(candidates.map(\.id))")
        check("the other capsule's windows of the same app are excluded",
              !candidates.contains { (30...32).contains(Int($0.id)) })
        check("and another app in the same capsule is excluded",
              !candidates.contains { $0.id == 40 })

        // Standing in the other capsule, the same key offers that capsule's three.
        store.focusedWindowID = 31
        store.settleFocusForTesting()
        check("standing in the other capsule offers its three instead",
              store.cycleCandidates(appOnly: true).map(\.id) == [30, 31, 32],
              "\(store.cycleCandidates(appOnly: true).map(\.id))")

        // And from Main, only what Main holds — the catch-all is a capsule like
        // any other, not a view of everything.
        store.focusedWindowID = 41
        store.settleFocusForTesting()
        check("cycling from Main offers only Main's windows",
              store.cycleCandidates(appOnly: true).map(\.id) == [41],
              "\(store.cycleCandidates(appOnly: true).map(\.id))")
    }

    /// The scope is the capsule holding the focused window, always.
    ///
    /// The strip shows every window at once, so an unscoped cycle would offer the
    /// whole bar. There is no setting for this any more: with one capsule per
    /// window there is exactly one answer to "which capsule am I in".
    private static func cyclingScopedToCapsule() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let work = store.groups[1].id
        let other = store.groups[2].id

        var all: [WindowInfo] = []
        for id in 50...52 { all.append(.testInstance(id: CGWindowID(id), bundleID: "com.vscode",
                                                     title: "Work \(id)", pid: 5)) }
        all.append(.testInstance(id: 53, bundleID: "com.terminal", title: "Term", pid: 6))
        for id in 60...61 { all.append(.testInstance(id: CGWindowID(id), bundleID: "com.vscode",
                                                     title: "Other \(id)", pid: 5)) }
        all.append(.testInstance(id: 70, bundleID: "com.notes", title: "Loose", pid: 7))
        all.append(.testInstance(id: 71, bundleID: "com.notes", title: "Loose2", pid: 7))
        store.windows = all
        store.noteWindowRefs(all)
        for id in 50...53 { store.add(CGWindowID(id), to: work) }
        for id in 60...61 { store.add(CGWindowID(id), to: other) }

        store.cycleOrder = .stripOrder
        store.focusedWindowID = 51
        store.settleFocusForTesting()

        // ⌃`: every window in the capsule, across apps.
        check("cycling all windows is scoped to the focused capsule",
              store.cycleCandidates(appOnly: false).map(\.id) == [50, 51, 52, 53],
              "\(store.cycleCandidates(appOnly: false).map(\.id))")
        // ⌘`: the capsule, then the app within it.
        check("cycling this app is scoped to the capsule too",
              store.cycleCandidates(appOnly: true).map(\.id) == [50, 51, 52],
              "\(store.cycleCandidates(appOnly: true).map(\.id))")

        // Standing in the other capsule scopes to that one instead.
        store.focusedWindowID = 60
        store.settleFocusForTesting()
        check("a different capsule scopes to itself",
              store.cycleCandidates(appOnly: false).map(\.id) == [60, 61],
              "\(store.cycleCandidates(appOnly: false).map(\.id))")

        // Main is a capsule like any other, and the windows nothing claims are
        // exactly the ones it holds.
        store.focusedWindowID = 70
        store.settleFocusForTesting()
        check("an unclaimed window cycles Main",
              store.cycleCandidates(appOnly: false).map(\.id) == [70, 71],
              "\(store.cycleCandidates(appOnly: false).map(\.id))")

        // A folded capsule still owns its windows. Skipping it would widen the
        // cycle to everything the moment a group was collapsed.
        store.setCollapsed(true, for: other)
        store.focusedWindowID = 60
        store.settleFocusForTesting()
        check("a collapsed capsule still scopes the cycle",
              store.cycleCandidates(appOnly: false).map(\.id) == [60, 61],
              "\(store.cycleCandidates(appOnly: false).map(\.id))")
    }

    /// Both new settings persist, and a file written before them still loads.
    private static func cyclingPersistence() {
        var state = PersistedState()
        state.cycleOrder = .stripOrder
        state.appCycleStaysInGroup = false
        guard let data = try? JSONEncoder().encode(state),
              let back = try? JSONDecoder().decode(PersistedState.self, from: data)
        else { return check("cycling settings round-trip", false) }
        check("cycle order round-trips", back.cycleOrder == .stripOrder)
        check("app cycle scope round-trips", back.appCycleStaysInGroup == false)

        let legacy = """
        {"groups":[{"id":"A","name":"Old","colorIndex":1,
          "members":[{"bundleID":"x","title":"t"}]}]}
        """
        guard let old = try? JSONDecoder().decode(PersistedState.self, from: Data(legacy.utf8))
        else { return check("a file predating the cycling settings decodes", false) }
        check("a file predating the cycling settings decodes", old.groups.count == 1)
        check("its group survives", old.groups.first?.members.count == 1)
        check("cycle order defaults to recency", old.cycleOrder == .recentlyUsed)
        check("app cycling defaults to staying in the group", old.appCycleStaysInGroup)

        // An unknown raw value must fall back, not fail the file — the shape that
        // once wiped every group.
        let future = """
        {"groups":[{"id":"A","name":"Keep","colorIndex":1,"members":[]}],"cycleOrder":"someLaterMode"}
        """
        let salvaged = try? JSONDecoder().decode(PersistedState.self, from: Data(future.utf8))
        check("an unknown cycle order does not fail the file", salvaged != nil)
        check("groups survive it", salvaged?.groups.first?.name == "Keep")
        check("and it falls back to the default", salvaged?.cycleOrder == .recentlyUsed)
    }

    /// The switcher's grid/list style, same shape as `cyclingPersistence`.
    private static func switcherStylePersistence() {
        var state = PersistedState()
        state.switcherStyle = .list
        guard let data = try? JSONEncoder().encode(state),
              let back = try? JSONDecoder().decode(PersistedState.self, from: data)
        else { return check("switcher style round-trips", false) }
        check("switcher style round-trips", back.switcherStyle == .list)

        let legacy = """
        {"groups":[{"id":"A","name":"Old","colorIndex":1,
          "members":[{"bundleID":"x","title":"t"}]}]}
        """
        guard let old = try? JSONDecoder().decode(PersistedState.self, from: Data(legacy.utf8))
        else { return check("a file predating switcher style decodes", false) }
        check("a file predating switcher style decodes", old.groups.count == 1)
        check("switcher style defaults to grid", old.switcherStyle == .grid)

        // An unknown raw value must fall back, not fail the file — the same
        // trap `cycleOrder` guards against.
        let future = """
        {"groups":[{"id":"A","name":"Keep","colorIndex":1,"members":[]}],"switcherStyle":"someLaterMode"}
        """
        let salvaged = try? JSONDecoder().decode(PersistedState.self, from: Data(future.utf8))
        check("an unknown switcher style does not fail the file", salvaged != nil)
        check("groups survive it", salvaged?.groups.first?.name == "Keep")
        check("and it falls back to the default", salvaged?.switcherStyle == .grid)
    }

    // MARK: - App stacks

    /// Collapsing one application's windows behind one icon.
    ///
    /// The distinction from clusters is the thing worth protecting: a stack is a
    /// *rule* about an application, so it has to survive its windows closing and
    /// pick up windows opened later without anything being told.
    private static func appStacks() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let a = WindowInfo.testInstance(id: 700, bundleID: "com.browser", title: "A")
        let b = WindowInfo.testInstance(id: 701, bundleID: "com.browser", title: "B")
        let c = WindowInfo.testInstance(id: 702, bundleID: "com.browser", title: "C")
        let other = WindowInfo.testInstance(id: 710, bundleID: "com.editor", title: "Editor")
        store.windows = [a, b, c, other]
        store.noteWindowRefs([a, b, c, other])
        for id in [700, 701, 702, 710] { store.add(CGWindowID(id), to: group) }

        check("four loose windows before stacking",
              items(store, in: group).filter { if case .window = $0 { true } else { false } }.count == 4)

        store.stackApp(bundleID: "com.browser", in: group)

        let drawn = items(store, in: group)
        let stacks = drawn.filter(\.isStack)
        check("the app collapses to one stack", stacks.count == 1, "\(stacks.count)")
        check("the stack holds all three of its windows",
              stacks.first?.windows.count == 3, "\(stacks.first?.windows.count ?? -1)")
        // The other app must be untouched — a stack is scoped to one bundle id.
        check("a different app is not swallowed",
              drawn.contains { if case .window(let w) = $0 { w.id == 710 } else { false } })

        // A window opened later joins with nothing being told, which is the whole
        // reason this is a rule rather than a list of window ids.
        let d = WindowInfo.testInstance(id: 703, bundleID: "com.browser", title: "D")
        store.windows = [a, b, c, d, other]
        store.noteWindowRefs([a, b, c, d, other])
        store.add(703, to: group)
        check("a window opened later joins the stack automatically",
              items(store, in: group).first(where: \.isStack)?.windows.count == 4)

        // Down to one window it is indistinguishable from an ordinary entry, so
        // it renders as one — but the *rule* survives, or closing windows would
        // silently destroy the stack the way it once destroyed clusters.
        store.windows = [a, other]
        check("a stack of one renders as a plain window",
              !items(store, in: group).contains(where: \.isStack))
        check("but the rule is not destroyed by window churn",
              store.isStacked("com.browser", in: group))
        store.windows = [a, b, c, d, other]
        check("and it re-forms when the windows come back",
              items(store, in: group).contains(where: \.isStack))

        // A clustered window is hand-picked; a stack is a blanket rule. The
        // specific arrangement has to win, or clustering would be undone by
        // stacking the same app.
        store.combine(700, into: 701, in: group)
        let withCluster = items(store, in: group)
        check("a cluster survives its app being stacked",
              withCluster.contains(where: \.isCluster))
        check("the stack takes only the windows the cluster left",
              withCluster.first(where: \.isStack)?.windows.count == 2,
              "\(withCluster.first(where: \.isStack)?.windows.count ?? -1)")

        store.unstackApp(bundleID: "com.browser", in: group)
        check("unstacking puts the windows back",
              !items(store, in: group).contains(where: \.isStack))
        check("and clears the rule", !store.isStacked("com.browser", in: group))
    }

    /// What a stack opens, and what its list contains.
    ///
    /// The reported bug: a stack of five Chrome windows in Main opened a Chrome
    /// window that was not in Main at all. The ordering helper re-derived its
    /// members from the bundle id against *every* window, so the badge counted
    /// the group's windows while the click, the hover list and the menu were
    /// working from a different set entirely.
    private static func appStackOpensItsOwnWindows() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let main = store.groups[1].id
        let elsewhere = store.groups[2].id

        let inMain = (1...3).map { i in
            WindowInfo.testInstance(id: CGWindowID(900 + i), bundleID: "com.browser",
                                    title: "Main \(i)", pid: 3)
        }
        let outside = WindowInfo.testInstance(id: 950, bundleID: "com.browser",
                                              title: "Elsewhere", pid: 3)
        store.windows = inMain + [outside]
        store.noteWindowRefs(store.windows)
        for w in inMain { store.add(w.id, to: main) }
        store.add(950, to: elsewhere)
        store.stackApp(bundleID: "com.browser", in: main)

        guard let stack = items(store, in: main).first(where: \.isStack) else {
            return check("the stack forms", false)
        }
        check("the stack holds only the group's windows",
              stack.windows.map(\.id).sorted() == [901, 902, 903],
              "\(stack.windows.map(\.id))")

        // The window outside the group is the most recently focused, so a helper
        // that ignored the group would put it first — and clicking the tile would
        // open it.
        store.focusedWindowID = 901
        store.settleFocusForTesting()
        store.focusedWindowID = 950
        store.settleFocusForTesting()

        let ordered = store.stackWindowsByRecency(stack.windows)
        check("the stack's order never leaves the group",
              !ordered.contains { $0.id == 950 }, "\(ordered.map(\.id))")
        check("and it opens one of its own windows",
              ordered.first.map { [901, 902, 903].contains(Int($0.id)) } == true,
              "\(ordered.first?.id ?? 0)")
        check("with the most recent of them leading",
              ordered.first?.id == 901, "\(ordered.map(\.id))")
        check("every member is offered", ordered.count == 3, "\(ordered.count)")
    }

    /// Stacking must not shove the icon to the end of the row.
    ///
    /// `applyManualOrder` can only place an unranked key beside its own app's
    /// windows, and stacking removes exactly those keys — so a brand-new
    /// `s<bundle>` key has no anchor and would drop the stack to the far right
    /// the instant it was made — the same trap that would have condemned hidden pins
    /// to the end of the row on the first drag.
    private static func appStackOrdering() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let first = WindowInfo.testInstance(id: 800, bundleID: "com.editor", title: "Editor")
        let a = WindowInfo.testInstance(id: 801, bundleID: "com.browser", title: "A")
        let b = WindowInfo.testInstance(id: 802, bundleID: "com.browser", title: "B")
        let last = WindowInfo.testInstance(id: 803, bundleID: "com.mail", title: "Mail")
        store.windows = [first, a, b, last]
        store.noteWindowRefs([first, a, b, last])
        for id in [800, 801, 802, 803] { store.add(CGWindowID(id), to: group) }
        store.setOrder(["w800", "w801", "w802", "w803"], in: group)

        // `stackApp` returns early when the rule is already there, so a case that
        // inherited a stack would never seed the arrangement it exists to test.
        // `freshStore` rules that out; assert it anyway, because a stack test
        // once passed while stacking nothing at all.
        check("this case starts unstacked", !store.isStacked("com.browser", in: group))

        store.stackApp(bundleID: "com.browser", in: group)
        check("the stack takes its leftmost member's place",
              store.order(in: group) == ["w800", "scom.browser", "w803"],
              "\(store.order(in: group))")
        check("and draws in that position",
              items(store, in: group).map(\.orderKey) == ["w800", "scom.browser", "w803"],
              "\(items(store, in: group).map(\.orderKey))")

        store.unstackApp(bundleID: "com.browser", in: group)
        check("unstacking restores the members to that position",
              store.order(in: group) == ["w800", "w801", "w802", "w803"],
              "\(store.order(in: group))")

        // A window of the same app that is *not* a member of this group must not
        // get a key in this group's arrangement. It never renders, so the damage
        // is silent: the dead keys simply accumulate in the persisted order, one
        // more on every unstack.
        let outsider = WindowInfo.testInstance(id: 804, bundleID: "com.browser", title: "Outside")
        store.windows = [first, a, b, last, outsider]
        store.noteWindowRefs([first, a, b, last, outsider])
        store.stackApp(bundleID: "com.browser", in: group)
        store.unstackApp(bundleID: "com.browser", in: group)
        check("a non-member window of the same app stays out of the arrangement",
              !store.order(in: group).contains("w804"),
              "\(store.order(in: group))")
    }

    /// A stack that drops to one window must not move.
    ///
    /// `foldAppStacks` needs two windows — with one left the tile is an ordinary
    /// entry — and `stackApp` deleted its members' own keys when it took their
    /// leftmost slot. So the survivor is unranked, has no same-app item left to
    /// sit beside, and `applyManualOrder` appends it to the far right: close two
    /// of three stacked editor windows and the third jumps across the capsule,
    /// then jumps back the moment a second one opens.
    private static func loneStackedWindowKeepsTheStacksSlot() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let editor = WindowInfo.testInstance(id: 820, bundleID: "com.editor", title: "Editor")
        let a = WindowInfo.testInstance(id: 821, bundleID: "com.browser", title: "A")
        let b = WindowInfo.testInstance(id: 822, bundleID: "com.browser", title: "B")
        let c = WindowInfo.testInstance(id: 823, bundleID: "com.browser", title: "C")
        let mail = WindowInfo.testInstance(id: 824, bundleID: "com.mail", title: "Mail")
        store.windows = [editor, a, b, c, mail]
        store.noteWindowRefs([editor, a, b, c, mail])
        for id in [820, 821, 822, 823, 824] { store.add(CGWindowID(id), to: group) }
        store.setOrder(["w820", "w821", "w822", "w823", "w824"], in: group)
        store.stackApp(bundleID: "com.browser", in: group)
        check("the stack sits between the two", 
              items(store, in: group).map(\.orderKey) == ["w820", "scom.browser", "w824"],
              "\(items(store, in: group).map(\.orderKey))")

        // Two of the three closed. The rule is untouched — the app is still
        // stacked here — so its one slot is still the stack's.
        store.windows = [editor, c, mail]
        check("the survivor holds the stack's place",
              items(store, in: group).map(\.orderKey) == ["w820", "w823", "w824"],
              "\(items(store, in: group).map(\.orderKey))")

        // And back: reopening a second window re-folds it in the same slot,
        // which is the half that made the jump look like flicker.
        store.windows = [editor, b, c, mail]
        store.noteWindowRefs([editor, b, c, mail])
        check("and it re-folds where it stood",
              items(store, in: group).map(\.orderKey) == ["w820", "scom.browser", "w824"],
              "\(items(store, in: group).map(\.orderKey))")

        // A window opening into a capsule that already stacks its application
        // needs no key of its own — the stack's slot is where it draws. One was
        // minted regardless, inert until the app was unstacked and the window
        // was then named twice in one arrangement.
        let d = WindowInfo.testInstance(id: 825, bundleID: "com.browser", title: "D")
        store.windows = [editor, b, c, d, mail]
        store.noteWindowRefs(store.windows)
        store.endLaunchGraceForTesting()
        store.focusedWindowID = 820
        store.settleFocusForTesting()
        store.captureNewWindows([825], focusHint: 820)
        check("a window of a stacked app takes no second slot",
              !store.order(in: group).contains("w825"), "\(store.order(in: group))")

        // Dragging the survivor has to move the slot the row ranks it by, or the
        // tile snaps back to where the stack stood.
        store.windows = [editor, c, mail]
        store.moveItem("w823", before: "w820", in: group)
        check("dragging the lone window moves the stack's slot",
              store.order(in: group) == ["scom.browser", "w820", "w824"],
              "\(store.order(in: group))")
        check("and the tile lands there",
              items(store, in: group).map(\.orderKey) == ["w823", "w820", "w824"],
              "\(items(store, in: group).map(\.orderKey))")

        // Unstacking puts the members back in that one place. The stray key a
        // pre-fix file carries must not survive it: later in the row, it is the
        // copy `applyManualOrder` would have ranked by.
        store.windows = [editor, b, c, mail]
        store.noteWindowRefs(store.windows)
        store.setOrder(["scom.browser", "w820", "w824", "w822"], in: group)
        store.unstackApp(bundleID: "com.browser", in: group)
        check("unstacking names each member exactly once",
              store.order(in: group) == ["w822", "w823", "w820", "w824"],
              "\(store.order(in: group))")
    }

    /// A stack's *position* must survive a relaunch.
    ///
    /// It did not, and nothing failed: `orderSnapshot` describes each key as an
    /// `OrderRef`, had no case for `s<bundle>`, and `compactMap` dropped it.
    /// `applyManualOrder` then has nowhere to put it but the end, a stack
    /// having no loose window of its own app to sit beside, so every stacked app
    /// came back on the far right of its capsule however it had been arranged — reported as "the relative positions of the apps in
    /// the groups changed after relaunch". Measured on the live file: four
    /// stacks across two groups, and not one `stacked` entry in any saved order.
    private static func appStackOrderSurvivesRelaunch() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let first = WindowInfo.testInstance(id: 810, bundleID: "com.editor", title: "Editor")
        let a = WindowInfo.testInstance(id: 811, bundleID: "com.browser", title: "A")
        let b = WindowInfo.testInstance(id: 812, bundleID: "com.browser", title: "B")
        let last = WindowInfo.testInstance(id: 813, bundleID: "com.mail", title: "Mail")
        store.windows = [first, a, b, last]
        store.noteWindowRefs([first, a, b, last])
        for id in [810, 811, 812, 813] { store.add(CGWindowID(id), to: group) }
        store.setOrder(["w810", "w811", "w812", "w813"], in: group)
        store.stackApp(bundleID: "com.browser", in: group)
        // The stack sits in the *middle* on purpose: at either end a bug that
        // sends it to the back is invisible half the time.
        check("the stack starts in the middle",
              store.order(in: group) == ["w810", "scom.browser", "w813"],
              "\(store.order(in: group))")

        store.saveNow()
        let saved = StateStore.load().groups.first { $0.id == group.uuidString }
        check("the stack's slot reaches disk",
              saved?.order.contains { if case .stacked("com.browser") = $0 { true } else { false } } == true,
              "\(saved?.order.count ?? -1) entries")

        // A fresh store over that file, with the same windows present: the
        // arrangement has to come back the way it was left.
        let relaunched = AppStore()
        relaunched.windows = [first, a, b, last]
        relaunched.noteWindowRefs([first, a, b, last])
        _ = relaunched.restorePass(against: [first, a, b, last])
        check("the stack rule survives", relaunched.isStacked("com.browser", in: group))
        check("and it comes back in its own slot, not at the end",
              relaunched.order(in: group) == ["w810", "scom.browser", "w813"],
              "\(relaunched.order(in: group))")
        check("so the capsule draws it in the middle",
              items(relaunched, in: group).map(\.orderKey) == ["w810", "scom.browser", "w813"],
              "\(items(relaunched, in: group).map(\.orderKey))")
    }

    /// The arrangement must come back the way it was left even though the
    /// windows come back *out of order* — which, after a reboot or a rebuild, is
    /// the normal case rather than the exceptional one.
    ///
    /// `restorePass` used to *append* each saved entry as it matched, so the
    /// restored row was in the sequence the windows happened to arrive rather
    /// than the sequence they were saved in. Two things made that permanent
    /// instead of merely momentary. A pin and a stack bind on the very first
    /// pass — they are rules the group already carries, with nothing to wait for
    /// — while every window has to wait for its application, so every launcher
    /// in a capsule migrated to the far left on every relaunch. And
    /// `orderSnapshot` wrote `live + savedOrder`, so a save taken mid-restore
    /// baked the arrival order onto disk and the original arrangement was gone
    /// for good. Measured on the live state file: Main's saved order led with
    /// three pins, a stack and three more pins, and every one of its 49 windows
    /// followed them.
    private static func orderSurvivesAStaggeredRestore() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let editor = WindowInfo.testInstance(id: 940, bundleID: "com.editor", title: "Editor")
        let a = WindowInfo.testInstance(id: 941, bundleID: "com.browser", title: "A")
        let b = WindowInfo.testInstance(id: 942, bundleID: "com.browser", title: "B")
        let mail = WindowInfo.testInstance(id: 943, bundleID: "com.mail", title: "Mail")
        let all = [editor, a, b, mail]
        store.windows = all
        store.noteWindowRefs(all)
        for window in all { store.add(window.id, to: group) }
        store.setOrder(["w940", "w941", "w942", "w943"], in: group)
        store.stackApp(bundleID: "com.browser", in: group)
        check("the arrangement starts editor, stack, mail",
              store.order(in: group) == ["w940", "scom.browser", "w943"],
              "\(store.order(in: group))")
        store.saveNow()

        // The relaunch. Mail is back first and the editor is still starting —
        // the stack, being a rule, is ready immediately.
        let relaunched = AppStore()
        relaunched.windows = [mail]
        relaunched.noteWindowRefs([mail])
        _ = relaunched.restorePass(against: [mail])
        check("a slot is held for the window that has not come back",
              relaunched.order(in: group).firstIndex(of: "scom.browser").map { index in
                  relaunched.order(in: group).firstIndex(of: "w943").map { $0 > index } ?? false
              } == true,
              "\(relaunched.order(in: group))")

        // A save here is what used to make the scramble permanent: the strip
        // saves on a debounce and on every membership edit, so a save landing
        // mid-restore is ordinary.
        relaunched.saveNow()
        let midway = StateStore.load().groups.first { $0.id == group.uuidString }
        check("a save mid-restore still describes the editor before the stack",
              midway.map { saved -> Bool in
                  let editorIndex = saved.order.firstIndex { if case .window(let ref) = $0 { ref.bundleID == "com.editor" } else { false } }
                  let stackIndex = saved.order.firstIndex { if case .stacked = $0 { true } else { false } }
                  guard let editorIndex, let stackIndex else { return false }
                  return editorIndex < stackIndex
              } == true,
              "\(midway?.order ?? [])")

        // The editor finishes launching.
        relaunched.windows = all
        relaunched.noteWindowRefs(all)
        _ = relaunched.restorePass(against: all)
        check("the late window lands in its own slot, not at the end",
              relaunched.order(in: group) == ["w940", "scom.browser", "w943"],
              "\(relaunched.order(in: group))")
        check("so the capsule draws it where it was left",
              items(relaunched, in: group).map(\.orderKey) == ["w940", "scom.browser", "w943"],
              "\(items(relaunched, in: group).map(\.orderKey))")

        // And the recovered arrangement is what reaches disk.
        relaunched.saveNow()
        let after = StateStore.load().groups.first { $0.id == group.uuidString }
        check("the restored arrangement round-trips",
              after.map { saved -> Bool in
                  let editorIndex = saved.order.firstIndex { if case .window(let ref) = $0 { ref.bundleID == "com.editor" } else { false } }
                  let stackIndex = saved.order.firstIndex { if case .stacked = $0 { true } else { false } }
                  let mailIndex = saved.order.firstIndex { if case .window(let ref) = $0 { ref.bundleID == "com.mail" } else { false } }
                  guard let editorIndex, let stackIndex, let mailIndex else { return false }
                  return editorIndex < stackIndex && stackIndex < mailIndex
              } == true,
              "\(after?.order ?? [])")
    }

    /// The general form of the staggered restore, and the shape the user
    /// actually reported: an arrangement that came back a little more scrambled
    /// after every rebuild.
    ///
    /// Two properties are asserted that the single-scenario case above cannot
    /// reach. Windows returning in *reverse* order must still land in their own
    /// slots — appending gets that exactly backwards, so it is the sharpest
    /// single test of the placement rule. And the arrangement must survive being
    /// saved and reloaded *repeatedly* while half of it is still missing, since
    /// the drift was cumulative: each session wrote its own arrival order down
    /// and the next session restored that faithfully, one step further from what
    /// had been arranged.
    private static func arrangementDoesNotDriftAcrossRelaunches() {
        let apps = ["com.f", "com.e", "com.d", "com.c", "com.b", "com.a"]
        let windows = apps.enumerated().map { index, bundleID in
            WindowInfo.testInstance(id: CGWindowID(960 + index), bundleID: bundleID,
                                    title: "W\(index)", pid: pid_t(960 + index))
        }
        // Deliberately the reverse of the app-name sort the sweep falls back to,
        // so a case that quietly stopped honouring the arrangement would show up
        // rather than agreeing with the default by accident.
        let arrangement = windows.map { "w\($0.id)" }

        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id
        store.windows = windows
        store.noteWindowRefs(windows)
        for window in windows { store.add(window.id, to: group) }
        store.setOrder(arrangement, in: group)
        store.saveNow()

        // Relaunch one: the windows come back last-first, one per pass, and the
        // strip saves in between as it does after any membership edit.
        let reversed = AppStore()
        for count in 1...windows.count {
            let back = Array(windows.suffix(count))
            reversed.windows = back
            reversed.noteWindowRefs(back)
            _ = reversed.restorePass(against: back)
            reversed.saveNow()
        }
        check("windows returning last-first still land in their own slots",
              reversed.order(in: group) == arrangement,
              "\(reversed.order(in: group))")
        check("and the capsule draws them that way",
              items(reversed, in: group).map(\.orderKey) == arrangement,
              "\(items(reversed, in: group).map(\.orderKey))")

        // Relaunch two and three, each seeing only part of the row before it
        // saves — which is what made the drift cumulative.
        var previous = reversed
        for round in 0..<2 {
            let partial = round == 0 ? Array(windows.prefix(2)) : Array(windows.dropFirst(3))
            let next = AppStore()
            next.windows = partial
            next.noteWindowRefs(partial)
            _ = next.restorePass(against: partial)
            next.saveNow()

            next.windows = windows
            next.noteWindowRefs(windows)
            _ = next.restorePass(against: windows)
            next.saveNow()
            check("round \(round + 1): the arrangement is unchanged",
                  next.order(in: group) == arrangement,
                  "\(next.order(in: group))")
            previous = next
        }
        check("nothing was dropped along the way",
              Set(previous.order(in: group)) == Set(arrangement),
              "\(previous.order(in: group))")

        // A window that never comes back holds its place rather than collapsing
        // the row around it: the remaining five stay in their saved sequence.
        let withoutMiddle = windows.filter { $0.id != windows[2].id }
        let gapped = AppStore()
        gapped.windows = withoutMiddle
        gapped.noteWindowRefs(withoutMiddle)
        _ = gapped.restorePass(against: withoutMiddle)
        check("a window that never returns leaves the rest in order",
              gapped.order(in: group) == withoutMiddle.map { "w\($0.id)" },
              "\(gapped.order(in: group))")
        gapped.saveNow()
        let held = StateStore.load().groups.first { $0.id == group.uuidString }
        check("and its slot is still described on disk, in place",
              held?.order.compactMap { ref -> String? in
                  if case .window(let member) = ref { return member.bundleID } else { return nil }
              } == apps,
              "\(held?.order.count ?? -1) entries")
    }

    /// Two windows open at once can share an exact title — two Terminal tabs,
    /// two blank documents — which makes them two distinct `savedOrder` slots
    /// carrying different window ids. `pruneDeadMembers` used to dedupe that
    /// list on app+title, the identity `savedMembers` correctly collapses on,
    /// and doing the same to `savedOrder` silently deleted one of the two: its
    /// slot never rebinds, so on the next relaunch it is drawn beside its
    /// sibling instead of at its saved position. Fails with app+title keying
    /// reinstated; passes because the dedupe now keys on `OrderRef` itself,
    /// which differs between the two because their window ids do.
    private static func savedOrderKeepsDistinctSameTitledWindows() {
        let a = WindowInfo.testInstance(id: 4001, bundleID: "com.term", title: "Same Title", pid: 4001)
        let b = WindowInfo.testInstance(id: 4002, bundleID: "com.term", title: "Same Title", pid: 4002)
        let c = WindowInfo.testInstance(id: 4003, bundleID: "com.other", title: "Different", pid: 4003)
        let windows = [a, b, c]

        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id
        store.windows = windows
        store.noteWindowRefs(windows)
        for window in windows { store.add(window.id, to: group) }
        let arrangement = [a, c, b].map { "w\($0.id)" }
        store.setOrder(arrangement, in: group)
        store.saveNow()

        // Relaunch: the periodic prune fires on its own schedule and is not
        // gated on restore progress, so it can run while both "Same Title"
        // slots are still unbound — which is exactly when the old dedupe threw
        // one away, before `restorePass` ever got a chance to claim it.
        let relaunched = AppStore()
        relaunched.windows = windows
        relaunched.noteWindowRefs(windows)
        relaunched.pruneDeadMembers()
        _ = relaunched.restorePass(against: windows)
        relaunched.saveNow()

        check("both same-titled windows keep their own saved-order slot",
              relaunched.order(in: group) == arrangement,
              "\(relaunched.order(in: group))")
    }

    /// A stacked app's launcher must still stand aside, and its windows must stop
    /// competing for titles.
    private static func appStackInteractions() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let a = WindowInfo.testInstance(id: 900, bundleID: "com.browser", title: "A")
        let b = WindowInfo.testInstance(id: 901, bundleID: "com.browser", title: "B")
        store.windows = [a, b]
        store.noteWindowRefs([a, b])
        store.add(900, to: group); store.add(901, to: group)
        store.stackApp(bundleID: "com.browser", in: group)

        // `pins(alongside:)` hides a launcher whose app has a window here. A
        // stack reports its windows precisely so that rule keeps working — a
        // launcher drawn beside the very windows it would have opened is the
        // duplicate that rule exists to prevent.
        store.pinApp(bundleID: "com.browser", in: group)
        let drawn = items(store, in: group)
        check("a stacked app's launcher still stands aside",
              !drawn.contains { if case .pinned = $0 { true } else { false } })

        // Titles disambiguate *loose* windows of one app. Stacked windows are
        // already behind one icon, so they must stop inflating that count.
        let layout = DeckLayout.compute(
            items: drawn, pinnedCount: 0, titlesEnabled: true,
            maxWidth: 1280, pillCount: 0, sectionCount: 1
        )
        check("stacked windows do not force titles",
              !layout.slots.contains { $0.showsTitle })
    }

    /// Adding a field is the safe kind of persistence change — but "safe" has
    /// been wrong before, so assert both directions: the new key round-trips, and
    /// a file written before it existed still decodes with everything intact.
    private static func appStackPersistence() {
        var state = PersistedState()
        state.groups = [PersistedGroup(id: UUID().uuidString, name: "Main",
                                       colorIndex: 0, members: [],
                                       stackedAppBundleIDs: ["com.browser", "com.editor"])]
        guard let data = try? JSONEncoder().encode(state),
              let back = try? JSONDecoder().decode(PersistedState.self, from: data)
        else { return check("app stacks round-trip", false) }

        check("a group's stacks round-trip",
              back.groups.first?.stackedAppBundleIDs.sorted() == ["com.browser", "com.editor"])

        // A file from before the feature. The groups in it are the thing that
        // must not be lost — a strict decode of one unknown-shaped field is what
        // wiped a full session of them once.
        let legacy = """
        {"groups":[{"id":"\(UUID().uuidString)","name":"Old","colorIndex":1,
          "members":[{"bundleID":"com.a","title":"T"}],"order":[],"clusters":[],
          "pinnedAppBundleIDs":["com.pinned"]}]}
        """
        guard let old = try? JSONDecoder().decode(PersistedState.self, from: Data(legacy.utf8))
        else { return check("a file predating app stacks still decodes", false) }
        check("a file predating app stacks still decodes", old.groups.count == 1)
        check("its group survives intact", old.groups.first?.members.count == 1)
        check("its pins survive", old.groups.first?.pinnedAppBundleIDs == ["com.pinned"])
        check("and stacks default to empty rather than failing the file",
              old.groups.first?.stackedAppBundleIDs.isEmpty == true)
    }

    // MARK: - App stack hover

    /// Leaving a stacked tile before the panel appears must cancel it.
    ///
    /// The reported bug: hover the stack briefly, move to another tile, and the
    /// list pops up anyway with the pointer somewhere else. The exit path
    /// recognised its own stack by `model.bundleID`, which is only set once the
    /// panel is *presented* — so during the delay it matched nothing, returned
    /// early, and never cancelled the pending show.
    ///
    /// The timer itself cannot be exercised here: `SelfTest.run` exits before the
    /// run loop turns, so nothing scheduled with `asyncAfter` ever fires. What is
    /// checkable, and is exactly where the bug was, is whether the work item is
    /// still live after the pointer leaves.
    private static func appStackHover() {
        let panel = AppStackPanel()
        let a = WindowInfo.testInstance(id: 1, bundleID: "com.a", title: "A")

        panel.hover(bundleID: "com.a", name: "A", windows: [a],
                    anchor: .zero, entering: true, timings: .defaults)
        check("hovering a stack schedules the panel", panel.hasPendingShowForTesting)

        panel.hover(bundleID: "com.a", name: "A", windows: [a],
                    anchor: .zero, entering: false, timings: .defaults)
        check("leaving before it appears cancels it", !panel.hasPendingShowForTesting)

        // Sliding from one stack straight onto another: SwiftUI delivers the new
        // tile's enter before the old tile's exit, so the stale exit must not
        // cancel the work just scheduled for the new one. Over-cancelling here
        // would make the second stack never open — the mirror of the bug above,
        // and the reason the guard cannot simply be removed.
        panel.hover(bundleID: "com.a", name: "A", windows: [a],
                    anchor: .zero, entering: true, timings: .defaults)
        panel.hover(bundleID: "com.b", name: "B", windows: [a],
                    anchor: .zero, entering: true, timings: .defaults)
        panel.hover(bundleID: "com.a", name: "A", windows: [a],
                    anchor: .zero, entering: false, timings: .defaults)
        check("a stale exit leaves the newer stack's panel scheduled",
              panel.hasPendingShowForTesting)

        panel.hide()
        check("hiding clears anything pending", !panel.hasPendingShowForTesting)

        // Warmth is shared with the window preview, because it describes the
        // strip and not one panel. Sliding along the bar is instant tile after
        // tile; arriving at a stacked app used to stall for the full delay,
        // which reads as the stack being broken rather than as a deliberate wait.
        StripWarmth.shared.hold("selftest")
        check("the strip reports itself warm", StripWarmth.shared.isWarm)
        panel.hover(bundleID: "com.c", name: "C", windows: [a],
                    anchor: .zero, entering: true, timings: .defaults)
        check("a warm strip shows a stack with no wait", !panel.hasPendingShowForTesting)
        check("and it is actually on screen", panel.isVisible)

        panel.hide()
        StripWarmth.shared.release("selftest", staying: 0)
        check("released warmth goes cold", !StripWarmth.shared.isWarm)

        // Cold again: the delay is back, or a pointer merely crossing the bar
        // would fire a panel at every stacked app it passed.
        panel.hover(bundleID: "com.d", name: "D", windows: [a],
                    anchor: .zero, entering: true, timings: .defaults)
        check("a cold strip waits before showing", panel.hasPendingShowForTesting)
        panel.hide()

        // A zero linger is the setting that exposed the seam between the two
        // panels: warmth has to last as long as something is actually on
        // screen, whatever the linger is set to. Releasing when the pointer
        // left the tile — while the list was still up for its grace period —
        // handed the answer to that setting, and the next tile waited the full
        // delay with a panel visibly in front of it.
        var noLinger = HoverTimings.defaults
        noLinger.warmWindow = 0
        StripWarmth.shared.hold("selftest")
        panel.hover(bundleID: "com.e", name: "E", windows: [a],
                    anchor: .zero, entering: true, timings: noLinger)
        check("a warm strip shows it at once with no linger set", panel.isVisible)
        StripWarmth.shared.release("selftest", staying: 0)
        check("the visible stack is itself what keeps the strip warm",
              StripWarmth.shared.isWarm)
        panel.hover(bundleID: "com.e", name: "E", windows: [a],
                    anchor: .zero, entering: false, timings: noLinger)
        check("leaving the tile stays warm while the panel is still on screen",
              StripWarmth.shared.isWarm)
        panel.hide()
        check("warmth ends with the panel when nothing lingers",
              !StripWarmth.shared.isWarm)

        // Resting on a row peeks that window full size, which is the stage the
        // list was missing: a stacked app's windows are the ones a thumbnail
        // serves worst, since they share an application and often a title.
        let b = WindowInfo.testInstance(id: 2, bundleID: "com.a", title: "B")
        let hidden = WindowInfo.testInstance(id: 3, bundleID: "com.a", title: "C",
                                             isMinimized: true)
        panel.mode = .thumbnailAndPeek
        panel.rowHoverForTesting(a, entering: true)
        check("resting on a row schedules a peek", panel.hasPendingPeekForTesting)

        // Sliding to the next row: SwiftUI delivers the new row's enter first,
        // so the stale exit must leave the newer row's peek alone — the same
        // ordering that governs the tiles on the strip.
        panel.rowHoverForTesting(b, entering: true)
        panel.rowHoverForTesting(a, entering: false)
        check("a stale row exit leaves the newer row's peek scheduled",
              panel.hasPendingPeekForTesting)
        panel.rowHoverForTesting(b, entering: false)
        check("leaving the row it was scheduled for cancels the peek",
              !panel.hasPendingPeekForTesting)

        // A minimised window has no rectangle on screen to draw over, so there
        // is nothing the illusion could be placed at.
        panel.rowHoverForTesting(hidden, entering: true)
        check("a minimised row schedules nothing", !panel.hasPendingPeekForTesting)

        // Off means off: the peek stage is a permission-hungry escalation and
        // the setting has to reach this panel too, not just the window preview.
        panel.mode = .thumbnail
        panel.rowHoverForTesting(a, entering: true)
        check("the peek stage honours the preview mode", !panel.hasPendingPeekForTesting)
        panel.mode = .thumbnailAndPeek
        panel.hide()
    }

    /// The peek's border is drawn inside the panel, so the panel is still the
    /// window's own rect to the point.
    ///
    /// The illusion is that the window came forward while the real one never
    /// moved, and it only holds while the image is where the window is. A border
    /// is exactly the kind of decoration that breaks it: `stroke` straddles the
    /// boundary and an outset shadow or padding would grow the frame, either of
    /// which draws the picture off its own window by a point or two — visible as
    /// a shimmer at the edges precisely when the window is buried and there is
    /// something behind it to disagree with.
    ///
    /// Appearance is not reachable from here; the frame is, and the frame is the
    /// half that can be wrong silently.
    private static func peekSitsExactlyOnItsWindow() {
        let peek = PeekOverlayController()
        // Derived from the screen, not written down. A literal rect tall enough
        // to look like a real window ran off the top on a laptop display, and
        // AppKit silently constrains a panel back onto the screen — so the first
        // version of this failed on the fixture rather than on the code. A real
        // window's rect is on screen by definition, which is the case worth
        // asserting.
        let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let rect = visible.insetBy(dx: 120, dy: 90)
        peek.show(image: NSImage(size: NSSize(width: 10, height: 10)), at: rect)

        check("the peek panel is the window's rect exactly",
              peek.frameForTesting == rect, "\(peek.frameForTesting) vs \(rect)")
        check("the peek is up", peek.isVisible)

        peek.hide()
        check("hiding takes the peek down", !peek.isVisible)
    }

    /// "Title, then peek": the chip is the whole panel, and resting on it is the
    /// escalation.
    ///
    /// The gesture already existed — `panelHover` never asked whether the panel
    /// was expanded — and was unreachable in every mode that had it, because the
    /// chip is replaced by the thumbnail after `thumbnailDelay`. What was
    /// missing was a mode in which the chip *stays*, which is why the fix is a
    /// case rather than a change to the peek path.
    ///
    /// `wantsThumbnail` is asserted first and deliberately: it read
    /// `self != .off`, so the new mode was swept in by the negative form and the
    /// panel would have grown out from under the pointer before it could be
    /// rested on — the mode would have behaved as `.thumbnailAndPeek`, and every
    /// peek assertion below would still have passed.
    private static func chipPeeksWithoutAThumbnail() {
        // The chip is all it draws, or there is nothing to rest on.
        check("title-and-peek never expands to a thumbnail",
              !PreviewMode.titleAndPeek.wantsThumbnail)
        // The promise the mode exists to keep intact: "Title only" still
        // requests nothing, which is why this is a fourth case and not a change
        // to `.off`.
        check("title-only still asks for no capture at all",
              !PreviewMode.off.wantsThumbnail && !PreviewMode.off.wantsPeek)

        let hover = HoverController()
        hover.timings = .defaults
        let a = WindowInfo.testInstance(id: 1, bundleID: "com.a", title: "A")
        let hidden = WindowInfo.testInstance(id: 2, bundleID: "com.a", title: "B",
                                             isMinimized: true)

        // A/B'd against the whole change: with `titleAndPeek` absent from
        // `wantsPeek` this is the check that fails, and it is the whole report.
        hover.mode = .titleAndPeek
        hover.entryHover(a, anchor: .zero, entering: true)
        hover.panelHoverForTesting(true)
        check("resting on the title chip schedules a peek",
              hover.hasPendingPeekForTesting)

        // Leaving ends it at once — the same dismissal contract the thumbnail
        // has, since it is the same panel.
        hover.panelHoverForTesting(false)
        check("leaving the chip cancels the peek", !hover.hasPendingPeekForTesting)
        hover.cancel()

        // A minimised window has no rectangle on screen to draw over, exactly as
        // in the stack list.
        hover.entryHover(hidden, anchor: .zero, entering: true)
        hover.panelHoverForTesting(true)
        check("a minimised window's chip schedules nothing",
              !hover.hasPendingPeekForTesting)
        hover.cancel()

        // And the modes that promise no peek still refuse one from the chip.
        for mode in [PreviewMode.off, .thumbnail] {
            hover.mode = mode
            hover.entryHover(a, anchor: .zero, entering: true)
            hover.panelHoverForTesting(true)
            check("[\(mode)] the chip honours the preview mode",
                  !hover.hasPendingPeekForTesting)
            hover.cancel()
        }
    }

    /// "Title only" in the stack list: nothing captured, and a row that is the
    /// same tile with its picture taken out rather than a shape of its own.
    ///
    /// Both halves were wrong at once. `mode` was consulted only for the peek,
    /// so the one mode that promises Screen Recording is never requested ran a
    /// capture per row; and gating the capture alone left the tile reserving a
    /// full-height frame for a picture it would never draw. The heights are
    /// asserted against each other rather than against literals — the fix that
    /// caused the second report was a pair of invented constants (38 and 78)
    /// that no other panel shared.
    private static func appStackTitleOnly() {
        let panel = AppStackPanel()
        let a = WindowInfo.testInstance(id: 1, bundleID: "com.a", title: "A")
        let b = WindowInfo.testInstance(id: 2, bundleID: "com.a",
                                        title: "A much longer window title than A")

        // A row is the single-window hover chip, not a tile of this panel's own.
        // The two are meant to be one object seen once and seen several times,
        // and this panel has twice grown geometry of its own — a 158x122 picture
        // tile, then a 158x78 box with an icon adrift in it.
        check("a list row is the hover chip's own height",
              AppStackPanel.listRowHeight == HoverController.captionHeight)

        StripWarmth.shared.hold("selftest")

        // The list never captures, in any mode. It used to draw a thumbnail per
        // row and gate that on `previewMode`, which meant "Title only" depended
        // on a flag being remembered in three places. A list of titles cannot
        // want a picture, so the mode has nothing to gate here and the promise
        // that Screen Recording is never requested holds by construction.
        for mode in [PreviewMode.thumbnailAndPeek, .thumbnail, .titleAndPeek, .off] {
            panel.mode = mode
            panel.hover(bundleID: "com.a", name: "A", windows: [a, b],
                        anchor: .zero, entering: true, timings: .defaults)
            check("[\(mode)] the stack list is up", panel.isVisible)
            check("[\(mode)] the list holds no images", panel.model.images.isEmpty)
            panel.model.onNeedsImage?(a)
            check("[\(mode)] and asks for no capture", panel.model.loading.isEmpty)
            panel.hide()
        }

        // Two windows, so the plate is two rows tall — and a third makes it
        // exactly one row taller. Sizing the plate from a different number than
        // the rows are drawn with is how the title-only box ended up tall and
        // empty, so the relation is asserted rather than the absolute value.
        panel.mode = .off
        panel.hover(bundleID: "com.a", name: "A", windows: [a, b],
                    anchor: .zero, entering: true, timings: .defaults)
        let twoRows = panel.contentHeightForTesting
        let twoRowWidth = panel.model.rowWidth
        panel.hide()

        let c = WindowInfo.testInstance(id: 3, bundleID: "com.a", title: "C")
        panel.hover(bundleID: "com.a", name: "A", windows: [a, b, c],
                    anchor: .zero, entering: true, timings: .defaults)
        check("a third window makes the plate exactly one row taller",
              panel.contentHeightForTesting - twoRows == AppStackPanel.listRowHeight + 1,
              "\(panel.contentHeightForTesting) vs \(twoRows)")
        // The long title is still the longest, so the width must not have moved
        // just because a short row joined it.
        check("width follows the longest title, not the row count",
              panel.model.rowWidth == twoRowWidth,
              "\(panel.model.rowWidth) vs \(twoRowWidth)")
        panel.hide()

        // A stack of identical short titles must still be readable, not a
        // sliver the width of the word "New Tab".
        let short = (1...3).map {
            WindowInfo.testInstance(id: CGWindowID(10 + $0), bundleID: "com.a", title: "New Tab")
        }
        panel.hover(bundleID: "com.a", name: "A", windows: short,
                    anchor: .zero, entering: true, timings: .defaults)
        check("a short-titled stack still gets a readable width",
              panel.model.rowWidth >= AppStackPanel.listMinWidth,
              "\(panel.model.rowWidth)")
        panel.hide()
        StripWarmth.shared.release("selftest", staying: 0)
    }

    // MARK: - ⌥Tab

    /// What ⌥Tab offers, and in what order.
    ///
    /// The list mirrors the strip, so most of its correctness is inherited from
    /// `sections`. What is *not* inherited, and is asserted here, is the handful
    /// of decisions layered on top: collapsed capsules still count, launchers
    /// only count while their app runs, and the ordering has to put the thing
    /// you are in first or a quick flip lands somewhere arbitrary.
    private static func switchEntries() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let main = store.main.id
        let work = store.groups[1].id
        let folded = store.groups[2].id

        // Five Chrome windows in Work, one in Main, one elsewhere — the reported
        // shape: "there should be 2 chrome, 1 is 5, 1 is 1".
        var all: [WindowInfo] = []
        for i in 1...5 {
            all.append(.testInstance(id: CGWindowID(400 + i), bundleID: "com.browser",
                                     title: "Work \(i)", pid: 3))
        }
        all.append(.testInstance(id: 410, bundleID: "com.browser", title: "Loose", pid: 3))
        all.append(.testInstance(id: 420, bundleID: "com.editor", title: "Folded away", pid: 4))
        store.windows = all
        store.noteWindowRefs(all)
        for i in 1...5 { store.add(CGWindowID(400 + i), to: work) }
        store.add(420, to: folded)
        store.stackApp(bundleID: "com.browser", in: work)
        store.setCollapsed(true, for: folded)

        let entries = store.switchEntries()
        let chrome = entries.filter { $0.title == "com.browser" }
        check("one entry per capsule the app has windows in", chrome.count == 2,
              "\(chrome.map { "\($0.groupName)×\($0.count)" })")
        check("the stacked capsule is one entry of five",
              chrome.contains { $0.groupID == work && $0.count == 5 },
              "\(chrome.map { "\($0.groupName)×\($0.count)" })")
        check("and the loose window is an entry of one",
              chrome.contains { $0.groupID == main && $0.count == 1 })

        // A folded capsule is still reachable from the keyboard. Mirroring the
        // strip means the same grouping, not the same visibility — the opposite
        // would hide windows the moment a group was collapsed.
        check("a collapsed capsule is still listed",
              entries.contains { $0.groupID == folded && $0.windows.contains { $0.id == 420 } },
              "\(entries.map(\.groupName))")

        // Item for item the same list the strip builds, so the two cannot drift.
        let drawn = store.sections(includingCollapsed: true)
            .flatMap { section in section.items.map { "\(section.id)/\($0.id)" } }
        check("every entry is an item the strip draws",
              Set(entries.map(\.id)).isSubset(of: Set(drawn)),
              "\(entries.map(\.id))")

        // Ordering: the thing you are in leads, so a quick ⌥Tab flips back to
        // it. This pins the observable property; the explicit hoist in
        // `orderedByRecency` guards a race the harness cannot produce, since
        // every focus change here updates `mruOrder` before anything reads it.
        store.focusedWindowID = 410
        store.settleFocusForTesting()
        check("the entry you are in leads",
              store.switchEntries().first?.windows.first?.id == 410,
              "\(store.switchEntries().first?.title ?? "-")")
        // Focus inside a stack promotes the *stack*, not one of its windows.
        store.focusedWindowID = 403
        store.settleFocusForTesting()
        let promoted = store.switchEntries().first
        check("focusing a window inside a stack promotes the stack",
              promoted?.count == 5 && promoted?.groupID == work,
              "\(promoted?.title ?? "-")×\(promoted?.count ?? -1)")
        check("and the list is otherwise unchanged in length",
              store.switchEntries().count == entries.count)

        // Launchers: in while the app runs, out when it does not. Both
        // directions, or the check passes with the filter deleted.
        let launchers = freshStore()
        let group = launchers.groups[1].id
        launchers.sampleRunningApps(windowOwnerPIDs: [], force: true)
        check("the fixture's app really is running",
              launchers.runningApps.all.contains("com.apple.finder"))
        launchers.pinApp(bundleID: "com.apple.finder", in: group)
        launchers.pin(PinnedApp(bundleID: "com.nonexistent.app", name: "Ghost"), in: group)
        let titles = Set(launchers.switchEntries().map(\.title))
        check("a running app with no windows is offered",
              launchers.switchEntries().contains { $0.item.launcherBundleID == "com.apple.finder" },
              "\(titles)")
        check("an application that is not running is not",
              !launchers.switchEntries().contains { $0.item.launcherBundleID == "com.nonexistent.app" },
              "\(titles)")

        commitTargets()
    }

    /// What committing each kind of entry does. Asserted through
    /// `commitTarget(for:)` rather than by driving the switcher, which needs a
    /// run loop `SelfTest.run` never turns.
    private static func commitTargets() {
        let store = freshStore()
        let group = store.groups[1].id

        let a = WindowInfo.testInstance(id: 500, bundleID: "com.browser", title: "A", pid: 3)
        let b = WindowInfo.testInstance(id: 501, bundleID: "com.browser", title: "B", pid: 3)
        let c = WindowInfo.testInstance(id: 502, bundleID: "com.editor", title: "C", pid: 4)
        let d = WindowInfo.testInstance(id: 503, bundleID: "com.editor", title: "D", pid: 4)
        store.windows = [a, b, c, d]
        store.noteWindowRefs([a, b, c, d])
        for id: CGWindowID in [500, 501, 502, 503] { store.add(id, to: group) }
        store.stackApp(bundleID: "com.browser", in: group)
        store.combine(503, into: 502, in: group)
        // 501 is the most recently used of the stack's two windows.
        store.focusedWindowID = 500
        store.settleFocusForTesting()
        store.focusedWindowID = 501
        store.settleFocusForTesting()

        let entries = store.switchEntries()
        guard let stack = entries.first(where: { $0.item.isStack }),
              let cluster = entries.first(where: { $0.item.isCluster })
        else { return check("the fixture builds a stack and a cluster", false) }

        check("a stack raises its most recent window",
              store.commitTarget(for: stack) == .focus(501),
              "\(store.commitTarget(for: stack))")
        check("a cluster raises all of its windows",
              store.commitTarget(for: cluster) == .focusAll([502, 503]),
              "\(store.commitTarget(for: cluster))")

        // A plain window entry, from a capsule with nothing folded into it.
        let plain = freshStore()
        let lone = WindowInfo.testInstance(id: 510, bundleID: "com.solo", title: "Solo", pid: 5)
        plain.windows = [lone]
        plain.noteWindowRefs([lone])
        guard let entry = plain.switchEntries().first else {
            return check("a lone window makes an entry", false)
        }
        check("a window entry raises itself", plain.commitTarget(for: entry) == .focus(510))
    }

    // MARK: - Diagnostics log

    /// The log has the same containment requirement as the state file: a
    /// self-test that wrote into the real log directory would interleave
    /// fabricated lines with a live session's, and the log's whole value is
    /// being trustworthy after the fact.
    private static func tracing() {
        let expected = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WINDOWDECK_STATE_DIR"]!)
            .appendingPathComponent("logs")
        check("log directory follows WINDOWDECK_STATE_DIR",
              Trace.directory.standardizedFileURL == expected.standardizedFileURL,
              Trace.directory.path)
        check("log is not in the real Application Support directory",
              !Trace.directory.path.contains("Application Support/WindowDeck"))

        // Level gating is what keeps `.debug` — which includes a line per rebind
        // decision — from being written during ordinary use. Assert both sides:
        // a test that only proved the kept line survives would pass with the
        // gate removed entirely.
        let marker = "selftest-marker-\(UUID().uuidString)"
        Trace.minimumLevel = .info
        Trace.log(.app, "kept \(marker)")
        Trace.debug(.app, "dropped \(marker)")
        Trace.flushForTesting()

        let contents = (try? String(contentsOf: Trace.logURL, encoding: .utf8)) ?? ""
        check("an info line reaches the file", contents.contains("kept \(marker)"))
        check("a debug line is dropped below its level", !contents.contains("dropped \(marker)"))

        Trace.minimumLevel = .debug
        Trace.debug(.app, "verbose \(marker)")
        Trace.flushForTesting()
        let after = (try? String(contentsOf: Trace.logURL, encoding: .utf8)) ?? ""
        check("raising the level admits debug lines", after.contains("verbose \(marker)"))
        Trace.minimumLevel = .info
    }

    // MARK: - Menu icon memoisation

    /// `NSImage.menuSized` rasterises a fresh bitmap every access, and
    /// `groupWithTargets` asks for one per candidate window per tile per redraw
    /// — N-squared, and once measured at 46% of the app's idle CPU. The cache is
    /// what stops that, so assert it actually returns the *same* instance rather
    /// than merely an equal-looking image.
    private static func menuIconCaching() {
        let finder = NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier == "com.apple.finder" }
        // A green test that asserted nothing has happened here before: without a
        // real running app there is no icon to cache and every check below would
        // pass vacuously.
        guard let pid = finder?.processIdentifier else {
            return check("Finder is running, so there is an icon to cache", false)
        }
        IconCache.forget(pid: pid)

        guard let first = IconCache.menuIcon(pid: pid) else {
            return check("a running app yields a menu icon", false)
        }
        check("menu icon is scaled to 16pt", first.size == NSSize(width: 16, height: 16))

        let second = IconCache.menuIcon(pid: pid)
        check("menu icon is memoised, not re-rasterised", second === first)

        IconCache.forget(pid: pid)
        let third = IconCache.menuIcon(pid: pid)
        check("forgetting a pid drops its menu icon too", third !== first)
    }
    // MARK: - Where a new window lands

    /// The single placement rule: a new window joins the capsule being worked in.
    ///
    /// There is deliberately no notion of a focus being "settled" any more. That
    /// existed to arbitrate against dead slots that tried to claim windows back,
    /// and nothing claims windows back — so the walk back through recent focus,
    /// and the two-second age threshold that decided which focus counted, are
    /// both gone. `focusHint` is simply the focus from before this pass.
    private static func capturing() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let working = store.groups[1].id     // where you are actually working
        let other = store.groups[2].id       // an app's window living elsewhere

        let mine = WindowInfo.testInstance(id: 100, bundleID: "com.editor", title: "Working here")
        let theirs = WindowInfo.testInstance(id: 101, bundleID: "com.sheets", title: "Elsewhere")
        store.windows = [mine, theirs]
        store.noteWindowRefs([mine, theirs])
        store.add(100, to: working)
        store.add(101, to: other)

        store.focusedWindowID = 100
        store.settleFocusForTesting()
        check("the capsule of the focused window is the target",
              store.captureTarget(focusHint: 100) == working,
              "\(String(describing: store.captureTarget(focusHint: 100)))")
        check("and it follows focus to another capsule",
              store.captureTarget(focusHint: 101) == other)

        // Main is a real answer, not the absence of one.
        let loose = WindowInfo.testInstance(id: 102, bundleID: "com.reader", title: "In Main")
        store.windows = [mine, theirs, loose]
        store.noteWindowRefs([mine, theirs, loose])
        store.focusedWindowID = 102
        store.settleFocusForTesting()
        check("working in Main files new windows into Main",
              store.captureTarget(focusHint: 102) == store.main.id,
              "\(String(describing: store.captureTarget(focusHint: 102)))")

        // Focus on something the strip does not draw — a desktop click, or an
        // application that is frontmost before it has a window. The last capsule
        // genuinely worked in stands; without this a desktop click would quietly
        // move you to Main and the next window opened would land there.
        store.focusedWindowID = 100
        store.settleFocusForTesting()
        check("the last real capsule is remembered", store.activeGroup.id == working)
        store.focusedWindowID = 999           // not a window on the strip
        check("focus on nothing keeps the last capsule active",
              store.activeGroup.id == working, "\(store.activeGroup.name)")
        check("and a window opened then still lands there",
              store.captureTarget(focusHint: 999) == working,
              "\(String(describing: store.captureTarget(focusHint: 999)))")

        // End to end, both directions — a test of one alone passes with the
        // derivation hardcoded. Auto-capture is paused for 20s after launch,
        // which is this whole process, so it has to be lifted first.
        store.endLaunchGraceForTesting()
        store.focusedWindowID = 100
        store.settleFocusForTesting()
        let born = WindowInfo.testInstance(id: 103, bundleID: "com.editor", title: "New")
        store.windows = [mine, theirs, loose, born]
        store.noteWindowRefs(store.windows)
        store.settleFocusForTesting()
        store.captureNewWindows([103], focusHint: 100)
        check("a window opened from Work joins Work", store.isMember(103, of: working),
              "\(store.group(of: 103).name)")

        store.focusedWindowID = 102
        store.settleFocusForTesting()
        let born2 = WindowInfo.testInstance(id: 104, bundleID: "com.editor", title: "New 2")
        store.windows = store.windows + [born2]
        store.noteWindowRefs(store.windows)
        store.settleFocusForTesting()
        store.captureNewWindows([104], focusHint: 102)
        check("a window opened from Main stays in Main", store.isMember(104, of: store.main.id),
              "\(store.group(of: 104).name)")
    }

    /// The guarantee the whole change exists for: a dead slot in another capsule
    /// cannot take a newly opened window, however well it matches.
    ///
    /// This is the bug that took three wrong fixes and fed itself — a seized
    /// window died in the wrong capsule, leaving a fresh slot for the next one.
    /// It is now unrepresentable rather than arbitrated, so the test is short.
    private static func aDeadSlotNeverClaimsANewWindow() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let working = store.groups[1].id
        let relic = store.groups[2].id
        store.endLaunchGraceForTesting()

        // An identical window of the same app, same title, same frame, filed in
        // another capsule and closed a moment ago. Every signal the old matcher
        // used points at `relic`.
        let rect = CGRect(x: 40, y: 40, width: 757, height: 559)
        let dead = WindowInfo.testInstance(id: 700, bundleID: "com.browser",
                                           title: "New Tab", frame: rect)
        let here = WindowInfo.testInstance(id: 701, bundleID: "com.editor",
                                           title: "Working here", frame: rect)
        store.windows = [dead, here]
        store.noteWindowRefs([dead, here])
        store.add(700, to: relic)
        store.add(701, to: working)
        check("the relic slot really is set up", store.isMember(700, of: relic))

        store.windows = [here]                      // the relic's window closes
        store.focusedWindowID = 701                 // you are working in `working`

        let fresh = WindowInfo.testInstance(id: 702, bundleID: "com.browser",
                                            title: "New Tab", frame: rect)
        store.windows = [here, fresh]
        store.noteWindowRefs([here, fresh])
        store.settleFocusForTesting()
        store.captureNewWindows([702], focusHint: 701)

        check("a new window joins the capsule being worked in",
              store.isMember(702, of: working), "702 is in \(store.group(of: 702).name)")
        check("and is not seized by the matching dead slot",
              !store.isMember(702, of: relic))
        check("it lands in exactly one capsule",
              store.groups.filter { !$0.isMain && $0.memberIDs.contains(702) }.count == 1)
    }


    /// **A tile that stands for several windows must be draggable between
    /// capsules, and it must arrive whole.**
    ///
    /// `moveItem(_:from:to:)` matched `w` and `p` and nothing else, so a stack
    /// (`s<bundle>`) and a cluster (`c<uuid>`) both fell through every branch:
    /// the drop landed, returned `true`, and did nothing. A stacked application
    /// could not be moved out of its capsule at all — reported on VS Code,
    /// stacked in Main and undraggable to Actelligent. The cluster half arrived
    /// with the cluster's own order key; before that a cluster ranked by its lead
    /// member, so the drag moved that one window and left the rest behind, which
    /// is the same fault with a different symptom.
    ///
    /// Both halves are asserted from the *drawn row* rather than from the
    /// membership sets, because the failure the user sees is a tile that will not
    /// move, and a check on `memberIDs` alone would pass on a stack whose rule
    /// stayed behind and unfolded into four loose tiles on arrival.
    private static func aMultiWindowTileDragsBetweenCapsules() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let main = store.main.id
        let work = store.groups[1].id

        let code = (0..<3).map { index in
            WindowInfo.testInstance(id: CGWindowID(600 + index), bundleID: "com.microsoft.VSCode",
                                    title: "Project \(index)", pid: 11)
        }
        let other = WindowInfo.testInstance(id: 610, bundleID: "com.other", title: "Other", pid: 12)
        store.windows = code + [other]
        store.noteWindowRefs(code + [other])
        store.stackApp(bundleID: "com.microsoft.VSCode", in: main)

        // The precondition, asserted rather than assumed: a stack needs two live
        // windows to fold, and a case that never draws one would pass with the
        // fix reverted.
        let before = items(store, in: main)
        check("Main draws the stack to begin with", before.contains { $0.isStack }, "\(before.map(\.orderKey))")

        store.moveItem("scom.microsoft.VSCode", from: main, to: work)
        check("every window of the stack joined the target",
              code.allSatisfy { store.isMember($0.id, of: work) })
        check("and none was left in the source",
              code.allSatisfy { !store.isMember($0.id, of: main) })
        let stacked = items(store, in: work)
        check("it arrives as a stack, not as loose tiles",
              stacked.contains { $0.isStack }, "\(stacked.map(\.orderKey))")
        check("the source no longer draws it",
              !items(store, in: main).contains { $0.isStack })
        // The rule is a standing instruction about that capsule, so dragging the
        // windows away does not revoke it.
        check("the source keeps its own stack rule",
              store.isStacked("com.microsoft.VSCode", in: main))

        // A cluster travels whole: the windows *and* the list the user built.
        store.add(600, to: main)
        store.add(601, to: main)
        store.combine(601, into: 600, in: main)
        guard let cluster = store.groups.first(where: { $0.id == main })?.clusters.first else {
            return check("a cluster was built in Main", false)
        }
        check("Main draws the cluster to begin with",
              items(store, in: main).contains { $0.isCluster })

        store.moveItem("c\(cluster.id.uuidString)", from: main, to: work)
        check("the cluster's windows joined the target",
              store.isMember(600, of: work) && store.isMember(601, of: work))
        check("the cluster itself moved with them",
              store.groups.first { $0.id == work }?.clusters.contains { $0.id == cluster.id } == true)
        check("and the source no longer owns it",
              store.groups.first { $0.id == main }?.clusters.isEmpty == true)
        check("the source keeps no dead cluster key",
              !store.order(in: main).contains("c\(cluster.id.uuidString)"),
              "\(store.order(in: main))")
        check("the target ranks it by its own key",
              store.order(in: work).contains("c\(cluster.id.uuidString)"),
              "\(store.order(in: work))")
    }

    /// **A hover that the content moved into is not a hover.**
    ///
    /// Both switcher panels keep the selection ring on screen by scrolling to it
    /// whenever the selection changes, and both let the pointer move the
    /// selection. Unguarded, those two make a loop: a wheel notch slides a new
    /// cell under a resting cursor, its `onHover` fires, the selection jumps
    /// there, the list re-centres on it, another cell arrives under the cursor.
    /// The list snaps back on every notch and cannot be scrolled at all — and the
    /// same loop runs from the keyboard, dragging the selection back to whatever
    /// the pointer is resting on after each tap. Reported on ⌥Tab as "I can't
    /// scroll, it sticks to the cursor".
    ///
    /// Not reachable through the panels themselves — they need a real pointer and
    /// a run loop — so the decision is lifted out into `PointerGate`, which is
    /// the part that was wrong.
    private static func aStillPointerDoesNotHover() {
        let shown = NSPoint(x: 100, y: 100)

        // The panel opening under the cursor must not seize the selection.
        check("a hover at the point the panel opened at is ignored",
              !PointerGate.accepts(shown, shownAt: shown, lastAccepted: nil))
        check("and so is one a hand's tremor away",
              !PointerGate.accepts(NSPoint(x: 102, y: 101), shownAt: shown, lastAccepted: nil))
        check("a deliberate move is not",
              PointerGate.accepts(NSPoint(x: 140, y: 100), shownAt: shown, lastAccepted: nil))

        // The bug: content scrolling under a pointer that has not moved reports
        // the identical screen point.
        let resting = NSPoint(x: 140, y: 100)
        check("a second hover from the very same point is content moving, not the pointer",
              !PointerGate.accepts(resting, shownAt: shown, lastAccepted: resting))

        // And the threshold here is exact, not the 4pt the first question uses:
        // crossing into the next cell can be a couple of points, `onHover` fires
        // once on entry, and a rejected hover is never retried — so a generous
        // threshold would stop the selection following a slow drag.
        check("but a slow drag into the next cell still counts",
              PointerGate.accepts(NSPoint(x: 141, y: 100), shownAt: shown, lastAccepted: resting))

        // The gate as the panels use it: reset on show, then one accept per
        // genuine move.
        var gate = PointerGate()
        gate.reset(at: shown)
        check("the gate ignores the cell that opened under the cursor",
              !gate.accepts(shown))
        check("it takes the first real move", gate.accepts(resting))
        check("and rejects the re-centre that follows it", !gate.accepts(resting))
        check("then takes the next real move", gate.accepts(NSPoint(x: 180, y: 100)))
    }

    /// A folded group is absent from `sections`, so seeding a fresh arrangement
    /// from there gave it an empty row and the first drag did nothing visible
    /// while persisting a one-entry order.
    private static func reorderingInsideAFoldedGroup() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let one = WindowInfo.testInstance(id: 800, bundleID: "com.a", title: "One")
        let two = WindowInfo.testInstance(id: 801, bundleID: "com.b", title: "Two")
        let three = WindowInfo.testInstance(id: 802, bundleID: "com.c", title: "Three")
        store.windows = [one, two, three]
        store.noteWindowRefs([one, two, three])
        for w in [one, two, three] { store.add(w.id, to: group) }
        store.setCollapsed(true, for: group)

        store.moveItem("w800", before: "w802", in: group)
        let order = store.order(in: group)
        check("a folded group seeds a full arrangement", order.count >= 3, "\(order)")
        check("the drag actually moved the item",
              order.firstIndex(of: "w800") ?? 0 > (order.firstIndex(of: "w801") ?? 0),
              "\(order)")
    }

    // MARK: - The all-groups panel

    /// The panel lists a group's windows in that group's own arrangement, so a
    /// drag there means the same thing as a drag in the strip.
    private static func allGroupsRowOrdering() {
        let a = WindowInfo.testInstance(id: 1, bundleID: "com.a", title: "A")
        let b = WindowInfo.testInstance(id: 2, bundleID: "com.b", title: "B")
        let c = WindowInfo.testInstance(id: 3, bundleID: "com.c", title: "C")

        let arranged = AllGroupsModel.ordered([a, b, c], by: ["w3", "w1", "w2"])
        check("the group's arrangement decides the row",
              arranged.map(\.id) == [3, 1, 2],
              "\(arranged.map(\.id))")

        // A group with no arrangement yet must keep the order it was given.
        //
        // Be clear about what this does and does not prove: `sorted(by:)` is not
        // *documented* as stable, which is why `ordered` carries an index
        // tiebreak — but the current implementation is stable in practice, at 3
        // elements and at 40. Deleting the tiebreak does not make this check
        // fail on this toolchain. It is kept as a guard against a future sort
        // that honours the documented contract, and this check pins the
        // behaviour we need rather than the mechanism that provides it.
        let many = (1...40).map {
            WindowInfo.testInstance(id: CGWindowID($0), bundleID: "com.many", title: "W\($0)")
        }
        let unarranged = AllGroupsModel.ordered(many, by: [])
        check("no arrangement keeps the input order",
              unarranged.map(\.id) == many.map(\.id),
              "\(unarranged.prefix(6).map(\.id))…")

        // A window the arrangement does not mention sorts last, and ties among
        // such windows keep their relative order.
        let partial = AllGroupsModel.ordered([a, b, c], by: ["w3"])
        check("unarranged windows follow, in order",
              partial.map(\.id) == [3, 1, 2],
              "\(partial.map(\.id))")

        // The strip's rule, in the panel that shows the same list: a window the
        // arrangement does not mention is placed beside its own application's
        // rather than behind everything. A folded group is only ever seen here,
        // so without this it keeps the scatter the strip no longer has.
        let sibling = WindowInfo.testInstance(id: 4, bundleID: "com.a", title: "A2")
        let beside = AllGroupsModel.ordered([a, b, c, sibling], by: ["w1", "w2", "w3"])
        check("an unarranged window joins its own app in the panel",
              beside.map(\.id) == [1, 4, 2, 3],
              "\(beside.map(\.id))")

        // A clustered window ranks at its *cluster's* slot, not its own — the
        // cluster took that key when it was made. Without this the panel calls
        // every clustered window unranked and drifts it to its application's
        // others while the strip draws the cluster in place, so the two describe
        // two different arrangements of one capsule.
        let clustered = AllGroupsModel.ordered([a, b, c], by: ["w2", "cX"],
                                               slot: { $0 == 2 ? "w2" : "cX" })
        check("a clustered window ranks at its cluster's slot in the panel",
              clustered.map(\.id) == [2, 1, 3],
              "\(clustered.map(\.id))")
    }

    // MARK: - Pruning

    private static func pruning() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        // One member of an app that is genuinely running, one of an app that is
        // not. Only the second may be dropped.
        let realBundle = "com.apple.finder"
        let live = WindowInfo.testInstance(id: 40, bundleID: realBundle, title: "Live")
        let ghostReal = WindowInfo.testInstance(id: 41, bundleID: realBundle, title: "Closed")
        let ghostGone = WindowInfo.testInstance(id: 42, bundleID: "com.nonexistent.app", title: "Gone")
        store.windows = [live, ghostReal, ghostGone]
        store.noteWindowRefs([live, ghostReal, ghostGone])
        store.add(40, to: group); store.add(41, to: group); store.add(42, to: group)

        // Only the first is still open.
        store.windows = [live]
        store.sampleRunningApps(windowOwnerPIDs: [], force: true)
        store.forcePruneForTesting()

        check("a live member is never pruned", store.isMember(40, of: group))
        check("a closed window of a running app is kept", store.isMember(41, of: group))
        check("a closed window of a quit app is dropped", !store.isMember(42, of: group))

        // Duplicated restore references collapse; distinct ones do not.
        let index = store.groups.firstIndex { $0.id == group }!
        store.groups[index].savedMembers = [
            MemberRef(bundleID: "com.a", title: "Same", windowID: 1),
            MemberRef(bundleID: "com.a", title: "Same", windowID: 2),
            MemberRef(bundleID: "com.a", title: "Same", windowID: 3),
            MemberRef(bundleID: "com.a", title: "Different", windowID: 4)
        ]
        store.forcePruneForTesting()
        let saved = store.groups[index].savedMembers
        check("identical references collapse to one",
              saved.filter { $0.title == "Same" }.count == 1, "\(saved.count)")
        check("a different document is kept",
              saved.contains { $0.title == "Different" })
    }

    // MARK: - Restoring

    private static func restoring() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let index = store.groups.firstIndex { !$0.isMain }!
        let group = store.groups[index].id

        store.groups[index].savedMembers = [
            MemberRef(bundleID: "com.x", title: "Exact", windowID: 500),
            MemberRef(bundleID: "com.y", title: "Report.docx", windowID: nil),
            MemberRef(bundleID: "com.z", title: "Never comes back", windowID: nil)
        ]

        // Same id, different title — the id must win.
        let byID = WindowInfo.testInstance(id: 500, bundleID: "com.x", title: "Title has changed")
        // Different id, title decorated — loose matching must catch it.
        let byLoose = WindowInfo.testInstance(id: 501, bundleID: "com.y", title: "Merging: Report.docx")
        let windows = [byID, byLoose]
        store.windows = windows
        store.noteWindowRefs(windows)

        let claimed = store.restorePass(against: windows)
        check("saved window ids are trusted in this session",
              store.windowIDsTrustworthyForTesting)
        check("window id beats a changed title", store.isMember(500, of: group))
        check("loose title match recovers a decorated title", store.isMember(501, of: group))
        check("restore reports what it claimed", claimed.contains(500) && claimed.contains(501))
        check("an absent window stays queued",
              store.groups[index].savedMembers.contains { $0.title == "Never comes back" })
        check("a matched reference is consumed",
              !store.groups[index].savedMembers.contains { $0.title == "Exact" })
    }

    // MARK: - Redraw cost

    /// The "Group with" list is a property of the **capsule**, not of the tile
    /// that opens it.
    ///
    /// It used to be built per window — a rank dictionary, two sorts and a
    /// truncated title per candidate — for every tile on every redraw, which a
    /// profile put at the largest single app-code cost inside the strip's
    /// redraw, for a menu that is open for at most one tile and usually none.
    /// The only thing that ever varied by window was which entry to mark as
    /// "this one", and that is asked of the entry now.
    ///
    /// So the property to pin is that the list really is the same list, and that
    /// marking it per window still answers correctly for every window in it.
    private static func menuModelIsSharedAcrossACapsule() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let a = WindowInfo.testInstance(id: 970, bundleID: "com.a", title: "A")
        let b = WindowInfo.testInstance(id: 971, bundleID: "com.b", title: "B")
        let c = WindowInfo.testInstance(id: 972, bundleID: "com.c", title: "C")
        let all = [a, b, c]
        store.windows = all
        store.noteWindowRefs(all)
        for window in all { store.add(window.id, to: group) }
        store.setOrder(["w970", "w971", "w972"], in: group)

        let targets = store.groupWithTargets(in: group)
        check("every window of the capsule is offered", targets.count == 3)
        check("the list is in strip order",
              targets.map(\.windowID) == [970, 971, 972], "\(targets.map(\.windowID))")

        // Equatable, and equal between calls. Without both, a tile carrying the
        // list can never compare equal to itself between redraws — which is the
        // mechanism that lets an unchanged tile skip its menu builder.
        check("two builds of one capsule's list are equal",
              store.groupWithTargets(in: group) == targets)

        // The per-window half. One list, three different answers.
        check("a window marks only itself",
              targets.filter { $0.isSelf(971) }.map(\.windowID) == [971],
              "\(targets.filter { $0.isSelf(971) }.map(\.windowID))")
        check("and its neighbours are all selectable",
              targets.filter { $0.windowID != 971 }.allSatisfy { !$0.isSelf(971) })
        check("the same list answers for a different window",
              targets.filter { $0.isSelf(972) }.map(\.windowID) == [972])

        // A cluster is entered through any member, so it is "this one" for all
        // of them — the case a naive `windowID ==` comparison would get wrong.
        store.combine(970, into: 971, in: group)
        let clustered = store.groupWithTargets(in: group)
        guard let cluster = clustered.first(where: { $0.isCluster }) else {
            return check("the capsule offers its cluster", false)
        }
        check("a cluster is not selectable from either member",
              cluster.isSelf(970) && cluster.isSelf(971))
        check("and is selectable from a window outside it", !cluster.isSelf(972))
    }

    /// A restore pass with nothing left to do must not write to `groups`.
    ///
    /// `@Observable` fires on assignment regardless of equality, so an
    /// unconditional write here rebuilds the whole strip — and this pass runs on
    /// every refresh for five minutes after launch, and longer whenever a group
    /// still holds a reference to something that never reopens. Measured against
    /// the perf log, the writes roughly doubled idle CPU across that window.
    ///
    /// The three pairs of assignments are guarded *separately* on purpose: a
    /// slot can bind its key while the row itself does not move, and one
    /// combined guard would drop the write that did happen.
    private static func restorePassIsQuietWhenNothingChanged() {
        let store = freshStore()
        guard store.groups.count >= 2 else { return check("a group exists", false) }
        let group = store.groups[1].id

        let editor = WindowInfo.testInstance(id: 980, bundleID: "com.editor", title: "Editor")
        let mail = WindowInfo.testInstance(id: 981, bundleID: "com.mail", title: "Mail")
        let all = [editor, mail]
        store.windows = all
        store.noteWindowRefs(all)
        for window in all { store.add(window.id, to: group) }
        store.setOrder(["w980", "w981"], in: group)
        store.saveNow()

        // The relaunch, with everything back at once: one pass binds the lot.
        let relaunched = AppStore()
        relaunched.windows = all
        relaunched.noteWindowRefs(all)
        _ = relaunched.restorePass(against: all)
        check("the arrangement came back", relaunched.order(in: group) == ["w980", "w981"],
              "\(relaunched.order(in: group))")
        check("membership came back",
              relaunched.isMember(980, of: group) && relaunched.isMember(981, of: group))
        // The precondition that makes the assertion below mean anything: the
        // saved arrangement is still there to be walked. A pass over an *empty*
        // savedOrder is quiet however the code is written.
        check("the saved arrangement is still held",
              relaunched.groups.first { $0.id == group }?.savedOrder.isEmpty == false)

        var wrote = false
        withObservationTracking { _ = relaunched.groups } onChange: { wrote = true }
        _ = relaunched.restorePass(against: all)
        check("a pass with nothing to do does not write `groups`", !wrote)

        // And it is quiet without being inert: a window that arrives late still
        // binds, which is the write the guards must not swallow.
        let late = WindowInfo.testInstance(id: 982, bundleID: "com.chat", title: "Chat")
        relaunched.groups[1].savedMembers = [
            MemberRef(bundleID: "com.chat", title: "Chat", windowID: 982)
        ]
        relaunched.windows = all + [late]
        relaunched.noteWindowRefs(all + [late])
        _ = relaunched.restorePass(against: all + [late])
        check("a late arrival still binds", relaunched.isMember(982, of: group))
    }

    /// Stale window descriptions are evicted on an install with **no clusters**.
    ///
    /// `pruneKnownRefs` was called from the bottom of `pruneClusters`, below its
    /// early return for "no group has any clusters" — so for most installs it
    /// was unreachable and `knownRefs` grew one entry per window ever seen for
    /// the life of the process. `launcherBirthplace` walks that whole dictionary
    /// per windowless app per refresh, so it gets slower with it.
    private static func staleDescriptionsArePrunedWithoutClusters() {
        let store = freshStore()
        let windows = (1...500).map {
            WindowInfo.testInstance(id: CGWindowID(4000 + $0), bundleID: "com.x", title: "W\($0)")
        }
        store.noteWindowRefs(windows)
        check("no group has a cluster", store.groups.allSatisfy { $0.clusters.isEmpty })
        check("descriptions accumulated past the threshold",
              store.knownRefCountForTesting > 400, "\(store.knownRefCountForTesting)")

        // Only one of them is still open, and nothing else refers to the rest.
        store.windows = [windows[0]]
        store.pruneClusters()
        check("descriptions are evicted even with no clusters to prune",
              store.knownRefCountForTesting <= 400, "\(store.knownRefCountForTesting)")
        check("the live window keeps its description",
              store.knownRefCountForTesting >= 1)
    }

    /// `windowCount` counts exactly what the capsule draws.
    ///
    /// Counted in place rather than through `windows(in:)`, which allocated the
    /// filtered array only to ask for its `count`. Main is the half worth
    /// asserting: its membership is the *complement* of everyone else's, so the
    /// two branches are different code and only one of them is obvious.
    private static func windowCountMatchesTheDrawnRow() {
        let store = freshStore()
        guard store.groups.count >= 3 else { return check("two groups exist", false) }
        let work = store.groups[1]
        let study = store.groups[2]

        let all = (1...6).map {
            WindowInfo.testInstance(id: CGWindowID(5000 + $0), bundleID: "com.x", title: "W\($0)")
        }
        store.windows = all
        store.noteWindowRefs(all)
        store.add(5001, to: work.id)
        store.add(5002, to: work.id)
        store.add(5003, to: study.id)

        for group in store.groups {
            check("\(group.name) counts what it draws",
                  store.windowCount(of: group) == store.windows(in: group).count,
                  "\(store.windowCount(of: group)) vs \(store.windows(in: group).count)")
        }
        check("a named capsule counts its own members",
              store.windowCount(of: store.groups[1]) == 2)
        check("Main counts the complement", store.windowCount(of: store.main) == 3)
    }

    // MARK: - Deck size

    /// The size setting must not be able to break the one property the layout
    /// guarantees: everything fits, at every scale, however crowded.
    ///
    /// The failure this is aimed at has happened before in a different form —
    /// "clamping a width *up* to a floor causes overflow" — and scaling
    /// `hardMinimumWidth` is exactly that shape of change, since it raises a
    /// floor the fair share can be pushed below. A busy strip at the largest
    /// scale is where that shows.
    private static func deckSizing() {
        let windows = (1...60).map {
            WindowInfo.testInstance(id: CGWindowID($0), bundleID: "com.x", title: "W\($0)")
        }
        let items = windows.map { DeckItem.window($0) }

        for scale in [DeckMetrics.minScale, 1, 1.25, DeckMetrics.maxScale] {
            let metrics = DeckMetrics(scale: scale)
            let result = DeckLayout.compute(items: items, pinnedCount: 0,
                                            titlesEnabled: true, maxWidth: 1240,
                                            pillCount: 3, sectionCount: 3,
                                            metrics: metrics)
            check("a crowded strip fits at \(scale)x", result.totalWidth <= 1240,
                  "\(result.totalWidth)")
            let content = result.slots.reduce(0) { $0 + $1.width }
                + CGFloat(max(result.slots.count - 3, 0)) * result.spacing
            check("its contents fit at \(scale)x", content <= 1240, "\(content)")
            check("every window still gets a slot at \(scale)x",
                  result.slots.count == items.count)
            check("no slot collapses to nothing at \(scale)x",
                  result.slots.allSatisfy { $0.width > 0 && $0.iconSize > 0 })
        }

        // The point of the setting: bigger really is bigger, on a row with room
        // to spare. Asserted on a *short* row, because a crowded one is capped by
        // the display and both scales would come back at maxWidth — which would
        // make this pass with the scale ignored entirely.
        let few = Array(items.prefix(4))
        let small = DeckLayout.compute(items: few, pinnedCount: 0, titlesEnabled: false,
                                       maxWidth: 1240, metrics: DeckMetrics(scale: 0.7))
        let large = DeckLayout.compute(items: few, pinnedCount: 0, titlesEnabled: false,
                                       maxWidth: 1240, metrics: DeckMetrics(scale: 1.6))
        check("a larger scale draws wider tiles",
              large.slots[0].width > small.slots[0].width)
        check("a larger scale draws bigger icons",
              large.slots[0].iconSize > small.slots[0].iconSize)
        check("a larger scale needs more of the strip",
              large.totalWidth > small.totalWidth)
        check("a larger scale is taller",
              DeckMetrics(scale: 1.6).height > DeckMetrics(scale: 0.7).height)

        // Out of range is clamped rather than honoured. `lenient` degrades a bad
        // *shape* to the default and says nothing about range, so a hand-edited
        // file is the one way an absurd value reaches this — and a strip taller
        // than the screen puts the slider that fixes it out of reach.
        check("an absurd scale is clamped", DeckMetrics(scale: 40).scale == DeckMetrics.maxScale)
        check("a zero scale is clamped", DeckMetrics(scale: 0).scale == DeckMetrics.minScale)
        check("a negative scale is clamped", DeckMetrics(scale: -3).scale == DeckMetrics.minScale)

        let store = freshStore()
        store.deckScale = 99
        check("the store clamps what it is given", store.deckScale == DeckMetrics.maxScale)
        store.deckScale = 1.1
        check("and keeps a value in range", store.deckScale == 1.1)
    }

    /// Adding a field is the safe kind of persistence change — but "safe" has
    /// been wrong before, so assert both directions.
    private static func deckSizePersistence() {
        var state = PersistedState()
        state.deckScale = 1.3
        guard let data = try? JSONEncoder().encode(state),
              let back = try? JSONDecoder().decode(PersistedState.self, from: data)
        else { return check("the deck size round-trips", false) }
        check("the deck size round-trips", back.deckScale == 1.3)

        let legacy = """
        {"groups":[{"id":"A","name":"Old","colorIndex":1,
          "members":[{"bundleID":"x","title":"t"}]}]}
        """
        guard let old = try? JSONDecoder().decode(PersistedState.self, from: Data(legacy.utf8))
        else { return check("a file predating the deck size decodes", false) }
        check("a file predating the deck size decodes", old.groups.count == 1)
        check("its group survives", old.groups.first?.members.count == 1)
        check("the deck size defaults to 1", old.deckScale == 1)

        // A wrong *shape* must degrade to the default rather than take the file
        // down — the failure that once replaced every group, pin and shortcut.
        let broken = """
        {"groups":[{"id":"A","name":"Keep","colorIndex":1,"members":[]}],"deckScale":"large"}
        """
        let salvaged = try? JSONDecoder().decode(PersistedState.self, from: Data(broken.utf8))
        check("a deck size of the wrong type does not fail the file", salvaged != nil)
        check("groups survive it", salvaged?.groups.first?.name == "Keep")
        check("and it falls back to the default", salvaged?.deckScale == 1)
    }

    // MARK: - Layout

    private static func layout() {
        let windows = (1...40).map { WindowInfo.testInstance(id: CGWindowID($0), bundleID: "com.x", title: "W\($0)") }
        let items = windows.map { DeckItem.window($0) }
        let result = DeckLayout.compute(items: items, pinnedCount: 0,
                                        titlesEnabled: true, maxWidth: 1240)
        check("layout never exceeds the display", result.totalWidth <= 1240,
              "\(result.totalWidth)")
        let content = result.slots.reduce(0) { $0 + $1.width }
            + CGFloat(max(result.slots.count - 1, 0)) * result.spacing
        check("content fits inside the panel", content <= 1240, "\(content)")
        check("every window gets a slot", result.slots.count == items.count)

        let pilled = DeckLayout.compute(items: items, pinnedCount: 0,
                                        titlesEnabled: true, maxWidth: 1240, pillCount: 5)
        check("capsules are charged to the budget", pilled.totalWidth <= 1240)
    }
}
