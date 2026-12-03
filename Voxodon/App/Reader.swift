// Voxodon. Copyright (c) 2026 William D'angelo (Furball).
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0. See LICENSE.md and NOTICE.

import Foundation
import SwiftUI
import Translation
import UIKit

/// Everything Voxodon is doing: which screen you're on, which post, which of the three zones
/// (the post, its actions, the menu), what's selected in each, and whether auto mode is reading.
///
/// Every gesture comes here, from VoiceOver or from Voxodon's own gesture surface, so both
/// behave identically.
@MainActor @Observable
final class Reader {
    enum Zone: Int, CaseIterable { case post, actions, menu }

    enum Screen: Hashable {
        case home, notifications, thread(String), profile(String), search(String), tag(String)

        var title: String {
            switch self {
            case .home: return "Home"
            case .notifications: return "Notifications"
            case .thread: return "Conversation"
            case .profile: return "Profile"
            case .search(let q): return "Search for \(q)"
            case .tag(let name): return "Hashtag \(Speech.tagWords(name))"
            }
        }
    }

    enum Item: Identifiable {
        case status(Status)
        case notification(AppNotification)
        case profile(Account, Relationship?)
        case tag(Tag)

        var id: String {
            switch self {
            case .status(let s): return "s" + s.id
            case .notification(let n): return "n" + n.id
            case .profile(let a, _): return "p" + a.id
            case .tag(let t): return "t" + t.name
            }
        }

        /// The post an action applies to, if there is one.
        var status: Status? {
            switch self {
            case .status(let s): return s
            case .notification(let n): return n.status
            case .profile, .tag: return nil
            }
        }
    }

    enum Action: Hashable {
        case reply, typeReply, like, boost, bookmark, revealWarning, describeMedia, openLink, conversation, profile
        case follow, openTag, again
        case mute, unmute, block, unblock, report
    }

    enum MenuItem: Hashable {
        case back, home, notifications, compose, search, myProfile, auto, settings, support
        case finishPractice, repeatInstruction
    }

    // MARK: State

    let session: Session
    private(set) var screens: [Screen] = [.home]
    private(set) var items: [Item] = []
    private(set) var index = 0
    var zone = Zone.post
    private(set) var actionIndex = 0
    private(set) var menuIndex = 0
    private(set) var isLoading = false
    private(set) var reachedEnd = false
    private(set) var error: String?
    private(set) var autoMode = false
    private(set) var unread = 0

    /// Posts whose content warning you asked to hear, and whose sensitive media you asked about.
    private var revealed: Set<String> = []
    private var mediaShown: Set<String> = []
    /// Descriptions made on the phone for photos without alt text, by media id.
    private(set) var generated: [String: String] = [:]
    /// Translations of posts in other languages, by post id, and languages that can't be
    /// translated on this iPhone yet.
    private(set) var translations: [String: String] = [:]
    private(set) var untranslatable: Set<String> = []
    @ObservationIgnored private var translating: Set<String> = []
    /// The piece of the current post being spoken, so the screen can follow along.
    private(set) var speakingPiece: String?
    @ObservationIgnored private var describing: Set<String> = []

    /// Sheets the view presents.
    var composing: ComposeRequest?
    var showingSettings = false
    var showingTips = false
    var openingLink: URL?
    var voiceReplying: VoiceReplyRequest?
    /// A mute, block or report waiting for the listener to confirm it.
    var moderating: ModerationRequest?
    var searching = false

    static let detailKey = "narrationDetail"
    static let describeKey = "describePhotos"
    static let translateKey = "translatePosts"
    static let lastSeenKey = "lastSeenNotification"

    init(session: Session) {
        self.session = session
    }

    // MARK: Practice

    /// Practice mode (the first-run tutorial): pretend posts, nothing sent anywhere, and every
    /// gesture reported as an event so the tutorial can tell when a step was done.
    private(set) var practice = false
    enum Event: Equatable { case next, previous, zone(Zone), like, actionStep, auto, finish, repeatInstruction }
    /// The latest gesture, and a count that changes with every one (so the same gesture twice
    /// still registers).
    private(set) var lastEvent: Event?
    private(set) var eventCount = 0

    init(practiceWith session: Session, posts: [Status]) {
        self.session = session
        practice = true
        items = posts.map(Item.status)
        reachedEnd = true
    }

    private func emit(_ event: Event) {
        guard practice else { return }
        lastEvent = event
        eventCount += 1
    }

    var screen: Screen { screens.last ?? .home }
    var current: Item? { items.indices.contains(index) ? items[index] : nil }

    var detail: NarrationDetail {
        NarrationDetail(rawValue: UserDefaults.standard.string(forKey: Self.detailKey) ?? "") ?? .simple
    }

    // MARK: Narration

    private func narrator(for item: Item) -> Narrator {
        var n = Narrator(detail: detail)
        n.myAccountID = session.me?.id
        n.generatedDescriptions = generated
        n.appLanguage = String(Speaker.languageCode.prefix(2))
        n.translatesPosts = Self.translates
        n.translations = translations
        n.untranslatable = untranslatable
        if let s = item.status?.display {
            n.readsPastWarnings = revealed.contains(s.id)
            n.describesSensitiveMedia = mediaShown.contains(s.id)
        }
        return n
    }

    func script(for item: Item) -> NarrationScript {
        switch item {
        case .status(let s):
            return narrator(for: item).script(for: s)
        case .notification(let note):
            return NotificationNarrator(narrator: narrator(for: item)).script(for: note)
        case .profile(let account, let relationship):
            return profileScript(account, relationship)
        case .tag(let tag):
            return NarrationScript(lines: [NarrationLine(part: .intro, text: "The hashtag \(Speech.tagWords(tag.name)). Double tap to hear its posts.", cue: nil)])
        }
    }

    /// What's read for the post you're on stays the same while you're on it: VoiceOver would
    /// otherwise start over (or read just the changed part) when a photo description arrives or
    /// a like changes the count. Moving to another post, or Read it again, takes a fresh copy.
    @ObservationIgnored private var heldScript: (id: String, script: NarrationScript)?

    var currentScript: NarrationScript? {
        guard let item = current else { return nil }
        if let held = heldScript, held.id == item.id { return held.script }
        let fresh = script(for: item)
        heldScript = (item.id, fresh)
        return fresh
    }

    /// Takes a fresh copy of the current post's words (after revealing a warning, for example).
    private func refreshScript() {
        heldScript = nil
        index = index   // tells the view to read it again
    }

    private func profileScript(_ a: Account, _ r: Relationship?) -> NarrationScript {
        let name = Speech.clean(Speech.dropCustomEmoji(a.displayName, keepNames: false))
        var lines = [NarrationLine(part: .intro, text: "This is \(name.isEmpty ? a.username : name)'s profile. That's \(Speech.handle(a.acct)).", cue: nil)]
        let bio = Speech.clean(HTMLText.plain(a.note ?? ""))
        if !bio.isEmpty { lines.append(NarrationLine(part: .body, text: "Their bio says: \(Speech.sentence(bio))", cue: nil)) }
        var stats: [String] = []
        if let n = a.statusesCount { stats.append(Speech.count(n, "post", "posts")) }
        if let n = a.followersCount { stats.append(Speech.count(n, "follower", "followers")) }
        if let n = a.followingCount { stats.append("following \(n)") }
        if !stats.isEmpty { lines.append(NarrationLine(part: .counts, text: Speech.sentence(Speech.capitalizedFirst(Speech.list(stats))), cue: nil)) }
        if a.id != session.me?.id, let r {
            var rel = r.following ? "You follow them." : (r.requested == true ? "You've asked to follow them." : "You don't follow them yet.")
            if r.followedBy { rel += " They follow you." }
            lines.append(NarrationLine(part: .counts, text: rel, cue: nil))
        }
        if case .profile = screen {
            lines.append(NarrationLine(part: .counts, text: "Their posts come next.", cue: nil))
        } else {
            lines.append(NarrationLine(part: .counts, text: "Double tap to open their profile.", cue: nil))
        }
        return NarrationScript(lines: lines)
    }

    /// What VoiceOver reads for the post zone's name: where you are.
    var positionLabel: String {
        let title = practice ? "Practice" : screen.title
        guard !items.isEmpty else { return title }
        return "\(title), \(index + 1) of \(items.count)\(reachedEnd ? "" : " so far")"
    }

    /// What VoiceOver reads for the post zone's value: the post itself.
    var postValue: String {
        if let script = currentScript { return script.spoken }
        if isLoading { return "Loading." }
        if let error { return "Something went wrong: \(error)" }
        return screen == .notifications ? "No notifications yet." : "Nothing here yet."
    }

    // MARK: Actions zone

    var actions: [Action] {
        guard let item = current else { return [] }
        if case .profile(let a, _) = item {
            var list: [Action] = []
            if case .profile = screen {} else { list.append(.profile) }
            if a.id != session.me?.id {
                list.append(.follow)
                if case .profile(_, let r) = item {
                    list.append(r?.muting == true ? .unmute : .mute)
                    list.append(r?.blocking == true ? .unblock : .block)
                }
                list.append(.report)
            }
            return list + [.again]
        }
        if case .tag = item { return [.openTag, .again] }
        guard let s = item.status?.display else {
            // A notification with no post, such as a new follower.
            if case .notification(let n) = item, n.account.id != session.me?.id { return [.profile, .mute, .block, .report, .again] }
            return [.profile, .again]
        }
        var list: [Action] = [.reply, .typeReply, .like]
        if s.canBoost { list.append(.boost) }
        list.append(.bookmark)
        if !s.spoilerText.isEmpty, !revealed.contains(s.id) { list.append(.revealWarning) }
        if s.sensitive, !s.mediaAttachments.isEmpty, !mediaShown.contains(s.id) { list.append(.describeMedia) }
        if s.card != nil || !SpokenBody(post: s, detail: .simple).webLinks.isEmpty { list.append(.openLink) }
        if s.repliesCount > 0 || s.inReplyToId != nil { list.append(.conversation) }
        list.append(.profile)
        // Anyone else's post can be muted, blocked or reported, right from the post.
        if s.account.id != session.me?.id && !practice { list += [.mute, .block, .report] }
        list.append(.again)
        return list
    }

    func title(_ action: Action) -> String {
        let s = current?.status?.display
        switch action {
        case .reply: return "Reply by voice"
        case .typeReply: return "Reply by typing"
        case .openTag: return "Hear this hashtag's posts"
        case .like: return s?.favourited == true ? "Unlike. You liked this." : "Like"
        case .boost: return s?.reblogged == true ? "Undo boost. You boosted this." : "Boost"
        case .bookmark: return s?.bookmarked == true ? "Remove bookmark. You bookmarked this." : "Bookmark"
        case .revealWarning: return "Hear what's behind the content warning"
        case .describeMedia: return "Describe the sensitive media"
        case .openLink: return "Open the link"
        case .conversation: return s?.repliesCount ?? 0 > 0 ? "Hear the replies" : "Hear the whole conversation"
        case .profile:
            let who = current.flatMap { item -> Account? in
                if case .notification(let n) = item { return n.account }
                if case .profile(let a, _) = item { return a }
                return item.status?.display.account
            }
            return "Go to \(who.map { Speech.clean($0.displayName).isEmpty ? $0.username : Speech.clean($0.displayName) } ?? "the author")'s profile"
        case .follow:
            if case .profile(_, let r) = current {
                if r?.following == true { return "Unfollow" }
                if r?.requested == true { return "Cancel follow request" }
            }
            return "Follow"
        case .again: return "Read it again"
        case .mute: return "Mute \(moderatedName). Stop hearing their posts"
        case .unmute: return "Unmute \(moderatedName)"
        case .block: return "Block \(moderatedName)"
        case .unblock: return "Unblock \(moderatedName)"
        case .report: return current?.status == nil ? "Report \(moderatedName)" : "Report this post"
        }
    }

    var actionValue: String {
        let list = actions
        guard !list.isEmpty else { return "Nothing to do here." }
        let i = min(actionIndex, list.count - 1)
        return "\(Speech.sentence(title(list[i]))) \(i + 1) of \(list.count)."
    }

    // MARK: Menu zone

    var menu: [MenuItem] {
        if practice { return [.finishPractice, .repeatInstruction] }
        var list: [MenuItem] = screens.count > 1 ? [.back] : []
        list += [.home, .notifications, .compose, .search, .myProfile, .auto, .settings, .support]
        return list
    }

    func title(_ item: MenuItem) -> String {
        switch item {
        case .back: return "Back to \(screens.dropLast().last?.title ?? "Home")"
        case .finishPractice: return "Finish practice and go to your timeline"
        case .repeatInstruction: return "Hear the instruction again"
        case .home: return "Home"
        case .notifications: return unread > 0 ? "Notifications, \(unread) new" : "Notifications"
        case .compose: return "Write a post"
        case .support: return "Support Voxodon with a tip"
        case .search: return "Search for people, hashtags and posts"
        case .myProfile: return "Your profile"
        case .auto: return autoMode ? "Auto reading is on. Turn it off" : "Auto reading. Reads post after post for you"
        case .settings: return "Settings"
        }
    }

    var menuValue: String {
        let list = menu
        let i = min(menuIndex, list.count - 1)
        return "\(Speech.sentence(title(list[i]))) \(i + 1) of \(list.count)."
    }

    // MARK: Gestures

    /// Swipe up (+1) or down (−1) inside the current zone.
    func step(_ delta: Int) {
        if autoMode { stopAuto(announce: false) }
        switch zone {
        case .post: emit(delta > 0 ? .next : .previous)
        case .actions: emit(.actionStep)
        case .menu: break
        }
        switch zone {
        case .post: stepPost(delta)
        case .actions:
            let n = actions.count
            guard n > 0 else { return SoundPlayer.shared.play(.edge) }
            actionIndex = (min(actionIndex, n - 1) + delta + n) % n
            SoundPlayer.shared.play(.item)
            speakIfOwnVoice(actionValue)
        case .menu:
            let n = menu.count
            menuIndex = (min(menuIndex, n - 1) + delta + n) % n
            SoundPlayer.shared.play(.item)
            speakIfOwnVoice(menuValue)
        }
    }

    private func stepPost(_ delta: Int) {
        let target = index + delta
        guard items.indices.contains(target) else {
            SoundPlayer.shared.play(.edge)
            if delta > 0 {
                if reachedEnd { speakIfOwnVoice("That's everything for now.", force: true) }
                else { Task { await loadMore() } }
            } else {
                speakIfOwnVoice("You're at the top.", force: true)
            }
            return
        }
        index = target
        actionIndex = 0
        describeAhead()
        translateAhead()
        speakingPiece = nil
        SoundPlayer.shared.play(delta > 0 ? .next : .previous)
        if let cue = currentScript?.lines.first?.cue.flatMap(Sound.init(cue:)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { SoundPlayer.shared.play(cue) }
        }
        if !Speaker.shared.voiceOverOn, let script = currentScript { speakLines(script.lines) }
        if index >= items.count - 3, !reachedEnd { Task { await loadMore() } }
    }

    /// Moves between the post, its actions and the menu (swipe right / left).
    func setZone(_ new: Zone, speak: Bool = true) {
        guard new != zone else { return }
        let sound: Sound = new == .post ? .toPost : (new == .actions ? .toActions : .toMenu)
        zone = new
        emit(.zone(new))
        SoundPlayer.shared.play(sound)
        guard speak else { return }
        switch new {
        case .post: speakIfOwnVoice("Post. " + postValue)
        case .actions: speakIfOwnVoice("Actions. " + actionValue)
        case .menu: speakIfOwnVoice("Menu. " + menuValue)
        }
    }

    func moveZone(_ delta: Int) {
        let next = zone.rawValue + delta
        guard let z = Zone(rawValue: next) else { return SoundPlayer.shared.play(.edge) }
        setZone(z)
    }

    /// Double tap: like on a post, do the selected action, or open the selected menu item.
    func activate() {
        switch zone {
        case .post:
            switch current {
            case .profile:
                if case .profile = screen { perform(.follow) } else { perform(.profile) }
            case .tag: perform(.openTag)
            default: perform(.like)
            }
        case .actions:
            let list = actions
            guard !list.isEmpty else { return }
            perform(list[min(actionIndex, list.count - 1)])
        case .menu:
            let list = menu
            open(list[min(menuIndex, list.count - 1)])
        }
    }

    /// Double tap and hold: reply to the post.
    func reply() {
        guard let s = current?.status else { return SoundPlayer.shared.play(.edge) }
        stopAuto(announce: false)
        voiceReplying = VoiceReplyRequest(replyTo: s.display)
    }

    func typeReply() {
        guard let s = current?.status else { return SoundPlayer.shared.play(.edge) }
        stopAuto(announce: false)
        composing = ComposeRequest(replyTo: s.display)
    }

    /// Escape (two-finger scrub), or Back in the menu.
    func back() {
        if zone != .post { setZone(.post); return }
        guard screens.count > 1 else { return SoundPlayer.shared.play(.edge) }
        screens.removeLast()
        SoundPlayer.shared.play(.back)
        Task { await load(announce: true) }
    }

    // MARK: Doing things

    func perform(_ action: Action) {
        guard let item = current else { return }
        let target = item.status
        switch action {
        case .reply: reply()
        case .typeReply: typeReply()
        case .openTag:
            if case .tag(let t) = item { push(.tag(t.name)) }
        case .like: change(.favourite, on: target, done: (.liked, "Liked."), undone: (.unliked, "Like removed."), was: target?.display.favourited)
        case .boost: change(.boost, on: target, done: (.boosted, "Boosted."), undone: (.unboosted, "Boost removed."), was: target?.display.reblogged)
        case .bookmark: change(.bookmark, on: target, done: (.bookmarked, "Bookmarked."), undone: (.unbookmarked, "Bookmark removed."), was: target?.display.bookmarked)
        case .revealWarning:
            guard let s = target?.display else { return }
            revealed.insert(s.id)
            readCurrent()
        case .describeMedia:
            guard let s = target?.display else { return }
            mediaShown.insert(s.id)
            readCurrent()
        case .openLink:
            guard let s = target?.display else { return }
            let url = s.card?.url.flatMap(URL.init(string:)) ?? SpokenBody(post: s, detail: .simple).webLinks.first
            if let url { SoundPlayer.shared.play(.link); openingLink = url }
        case .conversation:
            guard let s = target?.display else { return }
            push(.thread(s.id))
        case .profile:
            let account: Account?
            switch item {
            case .notification(let n): account = n.account
            case .profile(let a, _): account = a
            default: account = target?.display.account
            }
            if let account { push(.profile(account.id)) }
        case .follow:
            guard case .profile(let a, let r) = item, let client = session.client else { return }
            let on = !(r?.following == true || r?.requested == true)
            Task {
                do {
                    let updated = try await client.setFollow(a.id, on)
                    replaceCurrent(.profile(a, updated))
                    SoundPlayer.shared.play(on ? .liked : .unliked)
                    announce(on ? (updated.requested == true ? "Follow request sent." : "Following.") : "Unfollowed.")
                } catch { fail(error) }
            }
        case .again:
            readCurrent()
        case .mute, .unmute, .block, .unblock, .report:
            guard let account = moderatedAccount else { return }
            SoundPlayer.shared.play(.toActions)
            moderating = ModerationRequest(action: action, account: account, status: target?.display)
        }
    }

    // MARK: Mute, block, report

    /// Whose post (or profile, or notification) the current item is.
    private var moderatedAccount: Account? {
        switch current {
        case .profile(let a, _): return a
        case .notification(let n): return n.status?.display.account ?? n.account
        case .status(let s): return s.display.account
        default: return nil
        }
    }

    private var moderatedName: String {
        guard let a = moderatedAccount else { return "them" }
        let name = Speech.clean(Speech.dropCustomEmoji(a.displayName, keepNames: false))
        return name.isEmpty ? a.username : name
    }

    /// Carries out a confirmed mute, block or report.
    func moderate(_ request: ModerationRequest, reason: MastodonClient.ReportReason? = nil) {
        moderating = nil
        guard let client = session.client else { return }
        let a = request.account
        let name = Speech.clean(a.displayName).isEmpty ? a.username : Speech.clean(a.displayName)
        Task {
            do {
                switch request.action {
                case .mute, .unmute:
                    let r = try await client.setMute(a.id, request.action == .mute)
                    if request.action == .mute { removePosts(by: a.id) } else { updateRelationship(a, r) }
                    SoundPlayer.shared.play(request.action == .mute ? .unliked : .liked)
                    announce(request.action == .mute ? "Muted \(name). You won't hear their posts." : "Unmuted \(name).")
                case .block, .unblock:
                    let r = try await client.setBlock(a.id, request.action == .block)
                    if request.action == .block { removePosts(by: a.id) } else { updateRelationship(a, r) }
                    SoundPlayer.shared.play(request.action == .block ? .unliked : .liked)
                    announce(request.action == .block ? "Blocked \(name)." : "Unblocked \(name).")
                case .report:
                    let remote = a.acct.contains("@")
                    try await client.report(account: a.id, statusID: request.status?.id, reason: reason ?? .other, forward: remote)
                    SoundPlayer.shared.play(.sent)
                    announce("Reported. Your server's moderators will look at it\(remote ? ", and so will \(name)'s server" : ""). Thank you.")
                default:
                    break
                }
                Haptics.success()
            } catch { fail(error) }
        }
    }

    /// After a mute or block, that account's posts leave the list right away.
    private func removePosts(by accountID: String) {
        let before = items.count
        let currentID = current?.id
        items.removeAll { item in
            switch item {
            case .status(let s): return s.account.id == accountID || s.display.account.id == accountID
            case .notification(let n): return n.account.id == accountID
            case .profile(let a, _): return a.id == accountID && screen != .profile(accountID)
            case .tag: return false
            }
        }
        if items.count != before {
            heldScript = nil
            if let currentID, let i = items.firstIndex(where: { $0.id == currentID }) { index = i } else { index = min(index, max(0, items.count - 1)) }
        }
    }

    private func updateRelationship(_ account: Account, _ r: Relationship) {
        if let i = items.firstIndex(where: { if case .profile(let a, _) = $0 { return a.id == account.id }; return false }) {
            items[i] = .profile(account, r)
            heldScript = nil
        }
    }

    private func change(_ change: StatusChange, on wrapper: Status?, done: (Sound, String), undone: (Sound, String), was: Bool?) {
        if practice, let wrapper {
            // Pretend: change it here only, so it sounds and reads just like the real thing.
            var updated = wrapper.display
            switch change {
            case .favourite: updated.favourited = !(was ?? false); updated.favouritesCount += was == true ? -1 : 1; emit(.like)
            case .boost: updated.reblogged = !(was ?? false)
            case .bookmark: updated.bookmarked = !(was ?? false)
            default: break
            }
            apply(updated, to: wrapper.id)
            heldScript = nil
            SoundPlayer.shared.play(was == true ? undone.0 : done.0)
            Haptics.tap()
            announce(was == true ? undone.1 : done.1)
            return
        }
        guard let wrapper, let client = session.client else { return SoundPlayer.shared.play(.edge) }
        let undoing = was == true
        // Heard immediately; corrected if the server says no.
        SoundPlayer.shared.play(undoing ? undone.0 : done.0)
        Haptics.tap()
        announce(undoing ? undone.1 : done.1)
        Task {
            do {
                let result = try await client.perform(change, on: wrapper)
                if case .updated(let updated) = result { apply(updated, to: wrapper.id) }
            } catch { fail(error) }
        }
    }

    private func apply(_ updated: Status, to wrapperID: String) {
        for (i, item) in items.enumerated() {
            switch item {
            case .status(let s) where s.id == wrapperID || s.display.id == updated.id:
                items[i] = .status(s.replacingDisplay(with: updated))
            case .notification(var n) where n.status?.display.id == updated.id:
                n.status = n.status?.replacingDisplay(with: updated)
                items[i] = .notification(n)
            default: break
            }
        }
    }

    private func replaceCurrent(_ item: Item) {
        guard items.indices.contains(index) else { return }
        items[index] = item
    }

    func open(_ item: MenuItem) {
        switch item {
        case .back: zone = .post; back()
        case .finishPractice: emit(.finish)
        case .repeatInstruction: emit(.repeatInstruction)
        case .home: jump(to: .home)
        case .notifications: jump(to: .notifications)
        case .compose:
            SoundPlayer.shared.play(.toActions)
            composing = ComposeRequest(replyTo: nil)
        case .search:
            SoundPlayer.shared.play(.toActions)
            searching = true
        case .myProfile:
            if let id = session.me?.id { push(.profile(id)) } else { announce("Your profile isn't loaded yet.") }
        case .auto: toggleAuto()
        case .settings: showingSettings = true
        case .support: showingTips = true
        }
    }

    private func jump(to screen: Screen) {
        screens = [screen]
        zone = .post
        Task { await load(announce: true) }
    }

    func search(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        push(.search(q))
    }

    private func push(_ screen: Screen) {
        stopAuto(announce: false)
        screens.append(screen)
        zone = .post
        SoundPlayer.shared.play(.toPost)
        Task { await load(announce: true) }
    }

    /// Reads the current post again from the top (after revealing a warning, or on request).
    func readCurrent() {
        refreshScript()
        guard let script = currentScript else { return }
        SoundPlayer.shared.play(.toPost)
        speakLines(script.lines)
    }

    // MARK: Auto mode

    /// Two-finger double tap, or the menu: reads post after post until you stop it or the end.
    func toggleAuto() {
        emit(.auto)
        if autoMode { stopAuto(announce: true) } else { startAuto() }
    }

    private func startAuto() {
        guard current != nil else { return SoundPlayer.shared.play(.edge) }
        autoMode = true
        zone = .post
        SoundPlayer.shared.play(.autoOn)
        Speaker.shared.say("Auto reading.") { [weak self] in self?.autoRead() }
    }

    func stopAuto(announce: Bool) {
        guard autoMode else { return }
        autoMode = false
        Speaker.shared.stop()
        if announce {
            SoundPlayer.shared.play(.autoOff)
            Speaker.shared.say("Auto reading off.")
        }
    }

    private func autoRead() {
        guard autoMode, let script = currentScript else { return }
        speakLines(script.lines, interrupt: false) { [weak self] in
            guard let self, self.autoMode else { return }
            Task { @MainActor in
                if self.index + 1 < self.items.count {
                    self.index += 1
                    self.describeAhead()
                    self.translateAhead()
                    SoundPlayer.shared.play(.next)
                    if self.index >= self.items.count - 3 { await self.loadMore() }
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    self.autoRead()
                } else {
                    await self.loadMore()
                    if self.index + 1 < self.items.count {
                        self.index += 1
                        SoundPlayer.shared.play(.next)
                        self.autoRead()
                    } else {
                        self.autoMode = false
                        SoundPlayer.shared.play(.autoOff)
                        Speaker.shared.say("That's everything for now. Auto reading off.")
                    }
                }
            }
        }
    }

    // MARK: Describing photos

    /// Describes photos without alt text in this post and the next few, so a description is
    /// usually ready by the time you get there.
    func describeAhead() {
        guard UserDefaults.standard.object(forKey: Self.describeKey) as? Bool ?? true else { return }
        let window = items.indices.contains(index) ? items[index..<min(items.count, index + 4)] : []
        for item in window {
            guard let post = item.status?.display else { continue }
            for media in post.mediaAttachments where (media.description ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                guard generated[media.id] == nil, !describing.contains(media.id),
                      let url = media.type == "image" ? (media.previewUrl ?? media.url) : media.previewUrl else { continue }
                describing.insert(media.id)
                Task {
                    let text = await ImageDescriber.shared.describe(url)
                    self.describing.remove(media.id)
                    if let text {
                        self.generated[media.id] = text
                    }
                }
            }
        }
    }

    /// Describes the photos in one post, waiting at most `seconds`.
    private func describeNow(_ item: Item?, seconds: Double) async {
        guard UserDefaults.standard.object(forKey: Self.describeKey) as? Bool ?? true,
              let post = item?.status?.display else { return }
        let missing = post.mediaAttachments.filter {
            ($0.description ?? "").trimmingCharacters(in: .whitespaces).isEmpty && generated[$0.id] == nil
        }
        guard !missing.isEmpty else { return }
        await withTaskGroup(of: (String, String?).self) { group in
            for media in missing {
                guard let url = media.type == "image" ? (media.previewUrl ?? media.url) : media.previewUrl else { continue }
                group.addTask { (media.id, await ImageDescriber.shared.describe(url)) }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return ("", nil)
            }
            for await (id, text) in group {
                if id.isEmpty { group.cancelAll(); break }
                if let text { generated[id] = text }
            }
        }
    }

    // MARK: Translating

    static var translates: Bool { UserDefaults.standard.bool(forKey: translateKey) }

    /// Translates posts in other languages in this post and the next few, on the device, so a
    /// translation is usually ready by the time you get there.
    func translateAhead() {
        guard Self.translates else { return }
        let window = items.indices.contains(index) ? items[index..<min(items.count, index + 4)] : []
        for item in window { startTranslating(item) }
    }

    /// Translates one post's text, waiting at most `seconds` (for the first post on screen).
    private func translateNow(_ item: Item?, seconds: Double) async {
        guard Self.translates, let item else { return }
        startTranslating(item)
        let deadline = Date().addingTimeInterval(seconds)
        while let id = item.status?.display.id, translating.contains(id), Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func startTranslating(_ item: Item) {
        let app = String(Speaker.languageCode.prefix(2))
        guard let post = item.status?.display, translations[post.id] == nil, !translating.contains(post.id) else { return }
        let text = SpokenBody(post: post, detail: detail).text
        guard !text.isEmpty, let language = Narrator.language(of: post, text: text), !Narrator.same(language, app),
              !untranslatable.contains(String(language.prefix(2))) else { return }
        translating.insert(post.id)
        Task {
            let result = await Self.translate(text, from: String(language.prefix(2)), to: app)
            self.translating.remove(post.id)
            switch result {
            case .translated(let t): self.translations[post.id] = t
            case .notDownloaded: self.untranslatable.insert(String(language.prefix(2)))
            case .failed: break
            }
        }
    }

    enum TranslationResult { case translated(String), notDownloaded, failed }

    /// On the device, with Apple's Translation, when that language pair is downloaded.
    static func translate(_ text: String, from source: String, to target: String) async -> TranslationResult {
        guard #available(iOS 26.0, *) else { return .notDownloaded }
        let from = Locale.Language(identifier: source), to = Locale.Language(identifier: target)
        let status = await LanguageAvailability().status(from: from, to: to)
        guard status == .installed else { return .notDownloaded }
        do {
            let session = TranslationSession(installedSource: from, target: to)
            return .translated(try await session.translate(text).targetText)
        } catch {
            return .failed
        }
    }

    // MARK: Pieces

    /// A spoken piece of the current post: a whole line, or one sentence of a long one.
    struct Piece: Identifiable {
        let id: String
        let line: NarrationLine
        let text: String
        let firstOfLine: Bool
    }

    /// The current post in pieces: the text and quotes sentence by sentence, the rest by line.
    var currentPieces: [Piece] {
        guard let item = current, let script = currentScript else { return [] }
        return Self.pieces(script, id: item.id)
    }

    static func pieces(_ script: NarrationScript, id: String) -> [Piece] {
        var out: [Piece] = []
        for (i, line) in script.lines.enumerated() {
            let split = line.part == .body || line.part == .quote || line.text.count > 220
            let texts = split ? Sentences.split(line.text, language: line.language) : [line.text]
            for (j, text) in texts.enumerated() {
                out.append(Piece(id: "\(id)-\(i)-\(j)", line: line, text: text, firstOfLine: j == 0))
            }
        }
        return out
    }

    /// What VoiceOver reads for the post zone: the post, with each part's tone, language and
    /// pronunciations marked.
    var postAccessibilityValue: Text {
        guard let script = currentScript else { return Text(postValue) }
        var all = AttributedString()
        for (i, line) in script.lines.enumerated() {
            if i > 0 { all += AttributedString(" ") }
            all += SpokenText.forVoiceOver(line.text, part: line.part, language: line.language)
        }
        return Text(all)
    }

    // MARK: Speaking

    /// Reads the current post piece by piece, each line led by its sound, with its tone and
    /// language, and marks each piece as it starts so the screen scrolls along.
    func speakLines(_ lines: [NarrationLine], interrupt: Bool = true, then: (() -> Void)? = nil) {
        let id = current?.id ?? "x"
        let pieces = Self.pieces(NarrationScript(lines: lines), id: id)
        Speaker.shared.speak(pieces.map { piece in
            Speaker.Line(text: piece.text, sound: piece.firstOfLine ? piece.line.cue.flatMap(Sound.init(cue:)) : nil,
                         part: piece.line.part, language: piece.line.language,
                         onStart: { [weak self] in self?.speakingPiece = piece.id })
        }, interrupt: interrupt, then: then)
    }

    /// With VoiceOver, VoiceOver reads what's focused by itself; Voxodon only speaks for itself
    /// when VoiceOver is off (or when `force`, for things VoiceOver wouldn't otherwise say).
    private func speakIfOwnVoice(_ text: String, force: Bool = false) {
        if !Speaker.shared.voiceOverOn || force { Speaker.shared.say(text) }
    }

    func announce(_ text: String) { Speaker.shared.say(text) }

    private func fail(_ error: Error) {
        SoundPlayer.shared.play(.failed)
        Haptics.failure()
        Speaker.shared.say("That didn't work. \(error.localizedDescription)")
    }

    // MARK: Loading

    func load(announce: Bool = false) async {
        guard !practice, let client = session.client else { return }
        heldScript = nil
        isLoading = true
        error = nil
        reachedEnd = false
        index = 0
        actionIndex = 0
        defer { isLoading = false }
        do {
            switch screen {
            case .home:
                let fresh = try await client.feed(.home).map(Item.status)
                // The first post is read the moment it appears, so give its photos (and its
                // translation) a moment first.
                async let described: Void = describeNow(fresh.first, seconds: 3)
                async let translated: Void = translateNow(fresh.first, seconds: 3)
                _ = await (described, translated)
                items = fresh
            case .notifications:
                let notes = try await client.notifications()
                items = notes.map(Item.notification)
                if let newest = notes.first?.id { UserDefaults.standard.set(newest, forKey: Self.lastSeenKey) }
                unread = 0
            case .thread(let id):
                async let status = client.status(id: id)
                async let context = client.context(id: id)
                let focus = try await status
                let c = try await context
                items = (c.ancestors + [focus] + c.descendants).map(Item.status)
                index = c.ancestors.count
                reachedEnd = true
            case .profile(let id):
                async let account = client.account(id: id)
                async let posts = client.feed(.account(id, .posts))
                let a = try await account
                let r = id == session.me?.id ? nil : try? await client.relationship(id: id)
                items = [.profile(a, r)] + (try await posts).map(Item.status)
            case .search(let q):
                let found = try await client.search(q)
                items = found.accounts.map { .profile($0, nil) } + found.hashtags.map(Item.tag) + found.statuses.map(Item.status)
                reachedEnd = true
            case .tag(let name):
                items = try await client.feed(.tag(name)).map(Item.status)
            }
            if items.isEmpty { reachedEnd = true }
            describeAhead()
            translateAhead()
        } catch {
            self.error = error.localizedDescription
            fail(error)
        }
        if announce {
            var where_ = items.isEmpty ? "\(screen.title). \(postValue)" : "\(screen.title)."
            if case .search = screen, !items.isEmpty { where_ += " \(Speech.count(items.count, "result", "results"))." }
            if Speaker.shared.voiceOverOn {
                // VoiceOver reads the post itself when focus lands on it, starting with where you
                // are ("Home, 1 of 20"), so only speak up when there's nothing to read.
                if items.isEmpty { Speaker.shared.say(where_, interrupt: false) }
                firstTimeHint()
            } else {
                Speaker.shared.say(where_) { [weak self] in
                    guard let self, let script = self.currentScript else { return }
                    self.speakLines(script.lines) { self.firstTimeHint() }
                }
            }
        }
    }

    /// Once, the first time posts appear: how to go on.
    private func firstTimeHint() {
        let key = "heardFirstHint"
        guard !items.isEmpty, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        Speaker.shared.say("Swipe up for the next post, or double tap with two fingers and I'll keep reading.", interrupt: false)
    }

    func loadMore() async {
        guard !isLoading, !reachedEnd, let client = session.client else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let more: [Item]
            switch screen {
            case .home:
                guard case .status(let last)? = items.last else { return }
                more = try await client.feed(.home, maxID: last.id).map(Item.status)
            case .notifications:
                guard case .notification(let last)? = items.last else { return }
                more = try await client.notifications(maxID: last.id).map(Item.notification)
            case .profile(let id):
                guard case .status(let last)? = items.last else { return }
                more = try await client.feed(.account(id, .posts), maxID: last.id).map(Item.status)
            case .tag(let name):
                guard case .status(let last)? = items.last else { return }
                more = try await client.feed(.tag(name), maxID: last.id).map(Item.status)
            case .thread, .search:
                more = []
            }
            let have = Set(items.map(\.id))
            let fresh = more.filter { !have.contains($0.id) }
            if fresh.isEmpty { reachedEnd = true } else { items += fresh }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Checks for new notifications once a minute, for the menu's count and a sound.
    func watchNotifications() async {
        while !Task.isCancelled && !practice {
            if screen != .notifications, let client = session.client, let notes = try? await client.notifications() {
                let lastSeen = UserDefaults.standard.string(forKey: Self.lastSeenKey) ?? ""
                let count = lastSeen.isEmpty ? 0 : notes.prefix { $0.id != lastSeen }.count
                if lastSeen.isEmpty, let newest = notes.first?.id { UserDefaults.standard.set(newest, forKey: Self.lastSeenKey) }
                if count > unread, !autoMode { SoundPlayer.shared.play(.newPosts) }
                unread = count
            }
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
    }
}

struct ComposeRequest: Identifiable {
    let id = UUID()
    var replyTo: Status?
    /// Words to start with, such as a spoken reply being edited as text.
    var text = ""
}

struct ModerationRequest: Identifiable {
    let id = UUID()
    var action: Reader.Action
    var account: Account
    var status: Status?
}

struct VoiceReplyRequest: Identifiable {
    let id = UUID()
    var replyTo: Status
}
