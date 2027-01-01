import Foundation
import Observation

/// Holds what the Projects room shows: your projects, what is in them, and the folder they are in.
/// It also knows which project you are working in, for the other two rooms.
@MainActor
@Observable
final class ProjectsModel {
    enum Order: String, CaseIterable, Sendable { case newest = "Newest", name = "Name", biggest = "Biggest" }

    /// A folder that you picked, waiting for your yes.
    struct Plan: Identifiable, Equatable {
        var id: URL { folder }
        var folder: URL
        var advice: [String]
        /// How many projects can come along, and how big they are together.
        var projects: Int
        var bytes: Int
    }

    /// True once the app has looked in your folder.
    private(set) var isReady = false
    /// Why your folder can't be used right now, or nil.
    private(set) var missing: String?
    private(set) var all: [ProjectContents] = []
    /// Your recordings from before there were projects.
    private(set) var earlier: ProjectContents?
    /// New recordings go into this project, and the Directing room shows its recordings.
    private(set) var current: Project? { didSet { if current != oldValue { went(current) } } }
    /// The project whose page is open. nil shows all of them.
    private(set) var shown: Project?
    private(set) var folder: URL
    /// The room that is left on the drive, in bytes.
    private(set) var room: Int?
    private(set) var plan: Plan?
    /// What the app is doing with your files, or nil.
    private(set) var busy: String?
    private(set) var problem: String?
    /// The project with a recording that was cut off the last time, by a crash or a power cut.
    private(set) var rescued: String?
    var order: Order { didSet { defaults.set(order.rawValue, forKey: Self.orderKey) } }

    /// The project in which you are recording, Claude is working or a video is being made. Nothing in
    /// it moves meanwhile.
    var inUse: Project? { whereBusy() }
    /// Asks the other rooms.
    @ObservationIgnored var whereBusy: () -> Project? = { nil }
    /// Called when you go to another project.
    @ObservationIgnored var went: (Project?) -> Void = { _ in }
    /// Called before a recording moves or goes away, so that no other room has it open.
    @ObservationIgnored var letGo: (DirectableRecording) -> Void = { _ in }

    /// Your home folder. Folders in it are written without everything that comes before it.
    @ObservationIgnored var home = RecordingFiles.realHomeDirectory

    @ObservationIgnored private let work: WorkFolder
    @ObservationIgnored private let bin: Bin
    @ObservationIgnored private let measure: @Sendable (URL) -> Int?
    @ObservationIgnored private let earlierFolder: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var looks = 0
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var tidied: Set<URL> = []

    private static let currentKey = "projects.current", orderKey = "projects.order", movingKey = "projects.movingFrom"

    init(work: WorkFolder? = nil, bin: Bin = .mac, earlier: URL = RecordingFiles.earlierFolder, defaults: UserDefaults = .standard,
         room: @escaping @Sendable (URL) -> Int? = { Drive(of: $0).room }) {
        let work = work ?? WorkFolder(defaults: defaults)
        self.work = work
        self.bin = bin
        self.defaults = defaults
        measure = room
        earlierFolder = earlier
        folder = work.url
        order = defaults.string(forKey: Self.orderKey).flatMap(Order.init) ?? .newest
    }

    // MARK: - What the room shows

    var sorted: [ProjectContents] {
        switch order {
        case .newest: all.sorted { $0.changed > $1.changed }
        case .name: all
        case .biggest: all.sorted { $0.bytes > $1.bytes }
        }
    }

    var bytes: Int { all.reduce(0) { $0 + $1.bytes } }
    var isStandard: Bool { work.isStandard }
    /// Where new recordings go. Earlier recordings are only kept, so nothing new goes there.
    var target: Project? { current.flatMap { $0.isEarlier ? nil : $0 } }

    /// A folder the way Finder shows it, such as "Movies › Clipo".
    func place(of folder: URL) -> String {
        let start = Project.plain(home).path + "/"
        guard folder.path.hasPrefix(start) else { return (FileManager.default.componentsToDisplay(forPath: folder.path) ?? [folder.path]).joined(separator: " › ") }
        return folder.path.dropFirst(start.count).split(separator: "/").joined(separator: " › ")
    }

    func contents(of project: Project) -> ProjectContents? { project.isEarlier ? earlier : all.first { $0.project == project } }
    func isLocked(_ project: Project) -> Bool { busy != nil || inUse == project }
    func dismissProblem() { problem = nil }
    func dismissRescued() { rescued = nil }

    // MARK: - Looking

    /// The first look. Only once it is certain that no other copy of the app is open, because this
    /// finishes or clears away what a crash left behind, and that could be a running recording.
    func open() async {
        isOpen = true
        await refresh()
        if let old = defaults.string(forKey: Self.movingKey) {
            defaults.removeObject(forKey: Self.movingKey)
            problem = "The app stopped while it was moving your projects. Any that you miss here are still in \(place(of: URL(fileURLWithPath: old, isDirectory: true))). Choose that folder to see them."
        }
    }

    /// Looks again. Something may have changed in Finder, or your drive is back.
    func refresh() async {
        guard isOpen else { return }
        looks += 1
        let look = looks, folder = work.url, earlierFolder = self.earlierFolder
        var why: String?
        do { try await work.open() } catch { why = error.localizedDescription }
        guard look == looks else { return }
        let isGone = why != nil
        if isGone { tidied.remove(folder) } else if inUse == nil, tidied.insert(folder).inserted {
            let saved = await Task.detached { [bin] in
                let saved = await Rescue.recordings(in: folder)
                Project.tidy(folder, bin: bin)
                return saved
            }.value
            if let project = saved.first { rescued = project.name }
            // Another look that began in the meantime has not seen what was saved.
            if look != looks { return await refresh() }
        }
        let found = await Task.detached { [measure] () -> ([ProjectContents], ProjectContents, Int?) in
            (isGone ? [] : Project.all(in: folder).map(ProjectContents.init(of:)), ProjectContents(of: .earlier(in: earlierFolder)), isGone ? nil : measure(folder))
        }.value
        guard look == looks else { return }
        self.folder = folder
        missing = why
        all = found.0
        earlier = found.1.isEmpty ? nil : found.1
        room = found.2
        if let project = current, contents(of: project) == nil { current = nil }
        if let project = shown, contents(of: project) == nil { shown = nil }
        // The project you worked in the last time, also when its drive was away for a while.
        if current == nil, let saved = defaults.string(forKey: Self.currentKey) {
            current = (all + [earlier].compactMap { $0 }).first { $0.project.folder.path == saved }?.project
        }
        if !isReady { shown = current }
        isReady = true
    }

    /// Waits until the app is done with your files.
    func settle() async {
        while let now = job {
            await now.value
            if job == now { job = nil }
        }
    }

    // MARK: - Going to a project

    /// Works in this project from now on. Not while the app is still at work in another one.
    @discardableResult
    func use(_ project: Project) -> Bool {
        if project == current { return true }
        if let inUse {
            problem = "The app is still at work in “\(inUse.name)”. Go to another project when it is done."
            return false
        }
        current = project
        defaults.set(project.folder.path, forKey: Self.currentKey)
        return true
    }

    /// Opens the page of a project, or goes back to all of them. The project you look at is the one
    /// you work in.
    func show(_ project: Project?) {
        shown = project
        if let project, inUse == nil { use(project) }
    }

    /// Makes a project and goes to it.
    @discardableResult
    func make(_ name: String) -> Project? {
        guard busy == nil else { return nil }
        problem = nil
        if let inUse {
            problem = "The app is still at work in “\(inUse.name)”. Make a new project when it is done."
            return nil
        }
        do {
            try work.prepare()
            let project = try Project.make(name, in: folder)
            all.append(ProjectContents(of: project))
            use(project)
            lookSoon()
            return project
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    func rename(_ project: Project, to name: String) {
        guard !isLocked(project) else { return }
        problem = nil
        do {
            let new = try project.renamed(to: name)
            guard new != project else { return }
            replace(project, with: new)
            all = all.map { $0.project == project ? ProjectContents(of: new) : $0 }
        } catch {
            problem = error.localizedDescription
        }
        lookSoon()
    }

    /// The same project in another place.
    private func replace(_ old: Project, with new: Project) {
        if shown == old { shown = new }
        guard current == old else { return }
        current = new
        defaults.set(new.folder.path, forKey: Self.currentKey)
    }

    // MARK: - Changing what is in it

    private func lookSoon() {
        // A look that started earlier knows nothing about this change.
        looks += 1
        job = Task { await refresh() }
    }

    /// Does something with your files away from the window, and then looks again.
    private func change<Done: Sendable>(_ what: String, _ work: @escaping @Sendable () throws -> Done, then: @escaping (Done) -> Void = { _ in }) {
        guard busy == nil else { return }
        busy = what
        problem = nil
        job = Task {
            do { then(try await Task.detached(operation: work).value) } catch { problem = error.localizedDescription }
            await refresh()
            busy = nil
        }
    }

    func discard(_ recording: DirectableRecording, in project: Project) {
        guard !isLocked(project) else { return }
        letGo(recording)
        change("Moving a recording to the Bin") { [bin] in try project.discard(recording, into: bin) }
    }

    func discard(_ video: ProjectContents.Finished, in project: Project) {
        guard !isLocked(project) else { return }
        change("Moving a video to the Bin") { [bin] in try project.discard(video, into: bin) }
    }

    func discard(_ package: ProjectContents.Package, in project: Project) {
        guard !isLocked(project) else { return }
        change("Moving a folder to the Bin") { [bin] in try project.discard(package, into: bin) }
    }

    func discard(_ own: ProjectContents.Own, in project: Project) {
        guard !isLocked(project) else { return }
        change("Moving a file to the Bin") { [bin] in try project.discard(own, into: bin) }
    }

    /// Keeps the finished videos and throws away the recordings, which take up most of the room.
    func discardRecordings(in project: Project) {
        guard !isLocked(project) else { return }
        contents(of: project)?.recordings.forEach { letGo($0.recording) }
        change("Moving the recordings to the Bin") { [bin] in try project.discardRecordings(into: bin) }
    }

    func discard(_ project: Project) {
        guard !isLocked(project) else { return }
        contents(of: project)?.recordings.forEach { letGo($0.recording) }
        change("Moving “\(project.name)” to the Bin") { [bin] in try project.discard(into: bin) }
    }

    func move(_ recording: DirectableRecording, from old: Project, to new: Project) {
        guard !isLocked(old), !isLocked(new) else { return }
        letGo(recording)
        change("Moving a recording to “\(new.name)”") { [bin] in try new.take(recording, from: old, bin: bin) }
    }

    // MARK: - Another folder

    /// You picked another folder. When there is something to know or to choose first, that becomes a
    /// plan. Otherwise the app just goes there.
    func pick(_ picked: URL) {
        guard busy == nil, inUse == nil else { return }
        problem = nil
        let picked = Project.plain(picked)
        guard picked != folder || missing != nil else { return }
        do { if picked != work.standard { try WorkFolder.check(picked) } } catch {
            problem = error.localizedDescription
            return
        }
        plan = Plan(folder: picked, advice: WorkFolder.advice(for: picked), projects: all.count, bytes: bytes)
        if plan?.advice.isEmpty == true, all.isEmpty { carryOut(moving: false) }
    }

    func useMovies() { pick(work.standard) }
    func forgetPlan() { plan = nil }

    /// Goes to the picked folder, with or without your projects.
    func carryOut(moving: Bool) {
        guard let plan, busy == nil, inUse == nil else { return }
        self.plan = nil
        let projects = moving ? all.map(\.project) : []
        let drive = Drive(of: plan.folder)
        if !projects.isEmpty, let room = drive.room, room < plan.bytes + Drive.least, drive.number != Drive(of: folder).number {
            problem = "There isn't enough room for your projects in “\(plan.folder.lastPathComponent)”."
            return
        }
        for recording in all.flatMap(\.recordings) { letGo(recording.recording) }
        do {
            if plan.folder == work.standard {
                work.useStandard()
                if moving { try work.prepare() }
            } else {
                try work.choose(plan.folder)
            }
        } catch {
            problem = error.localizedDescription
            return
        }
        let old = folder, new = work.url, before = current
        guard !projects.isEmpty else {
            lookSoon()
            return
        }
        busy = "Moving your projects"
        defaults.set(old.path, forKey: Self.movingKey)
        job = Task { [bin] in
            var left: [String] = []
            for (index, project) in projects.enumerated() {
                busy = "Moving “\(project.name)”, \(index + 1) of \(projects.count)"
                do {
                    let moved = try await Task.detached { try project.moved(to: new, bin: bin) }.value
                    if project == before { defaults.set(moved.project.folder.path, forKey: Self.currentKey) }
                    if !moved.isOldOneGone { left.append("“\(project.name)” was copied, but the old one couldn't go to the Bin. It is still in \(place(of: old)).") }
                } catch {
                    left.append("“\(project.name)” couldn't be moved and is still in \(place(of: old)). \(error.localizedDescription)")
                }
            }
            defaults.removeObject(forKey: Self.movingKey)
            await refresh()
            problem = left.isEmpty ? nil : left.joined(separator: "\n")
            busy = nil
        }
    }
}
