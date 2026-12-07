import AppKit
import XCTest
import SwiftUI
@testable import SINotch

final class CronCatalogTests: XCTestCase {
    private static let fixture = SchedulePayload(version: 1, groups: [
        .init(provider: "codex", profile: "", status: "ok", more: false, rows: [
            .init(id: "later", name: "Review dependencies", schedule: "FREQ=WEEKLY", state: "active", next: 1_900_000_000, last: nil, timezone: "", result: ""),
            .init(id: "paused", name: "Archived task", schedule: "", state: "paused", next: 100, last: nil, timezone: "", result: ""),
            .init(id: "next", name: "Release checks", schedule: "FREQ=DAILY", state: "active", next: 1_800_000_000, last: nil, timezone: "UTC", result: "")
        ]),
        .init(provider: "hermes", profile: "research", status: "ok", more: false, rows: []),
        .init(provider: "hermes", profile: "offline-demo", status: "unavailable", more: false, rows: [])
    ])
    @MainActor func testOrderDisclosureRefreshAndOfflineScopes() async throws {
        let catalog = CronCatalog()
        let local = ScheduleTarget(connection: nil, connected: true)
        var remote = RemoteSSHConnection(name: "Test host")
        remote.profiles = [.init(id:"default",home:"/fixture",displayName:"Research",enabled:true,showSessionText:false,pluginInstalled:true,connectionId:nil)]
        let offline = ScheduleTarget(connection:remote,connected:false)
        await catalog.refresh([local,offline],fetch:{ connection in
            XCTAssertNil(connection,"An offline connection is never queried")
            return Self.fixture
        })
        XCTAssertEqual(catalog.sections.count,5)
        let first = try XCTUnwrap(catalog.sections.first)
        XCTAssertEqual(first.id,"local/codex/")
        XCTAssertEqual(first.rows.map(\.id),["next","later","paused"])
        XCTAssertEqual(catalog.sections.filter { $0.status=="offline" }.count,2)
        XCTAssertEqual(catalog.populatedSections.map(\.id), ["local/codex/"])
        XCTAssertEqual(catalog.unavailableHosts.count, 2)
        XCTAssertEqual(catalog.refreshDelay(at: Date(timeIntervalSince1970: 1_799_999_950)), 15_000_000_000)
        XCTAssertEqual(catalog.refreshDelay(at: Date(timeIntervalSince1970: 1_799_999_900)), 60_000_000_000)
        catalog.expanded.insert(first.id)
        await catalog.refresh([local],fetch:{ _ in Self.fixture })
        XCTAssertEqual(catalog.expanded,[first.id])
        XCTAssertFalse(catalog.sections.contains { $0.host=="Test host" })
        // A remote packet cannot invent profiles outside the selected connector.
        await catalog.refresh([.init(connection:remote,connected:true)],fetch:{ _ in Self.fixture })
        XCTAssertEqual(catalog.sections.count,2)
        XCTAssertTrue(catalog.sections.allSatisfy { $0.status=="unavailable" && $0.rows.isEmpty })
    }

    @MainActor func testNearestGroupsIgnorePausedTimestampsAndMissingSources() async {
        let catalog = CronCatalog()
        func job(_ id: String, _ state: String, _ next: Double) -> ScheduleEntry {
            .init(id: id, name: id, schedule: "", state: state, next: next, last: nil, timezone: "", result: "")
        }
        await catalog.refresh([.init(connection: nil, connected: true)]) { _ in
            .init(version: 1, groups: [
                .init(provider: "hermes", profile: "late", status: "ok", more: false, rows: [job("late", "scheduled", 100)]),
                .init(provider: "hermes", profile: "paused", status: "ok", more: false, rows: [job("paused", "paused", 1)]),
                .init(provider: "hermes", profile: "empty", status: "empty", more: false, rows: []),
                .init(provider: "codex", profile: "", status: "ok", more: false, rows: [job("first", "scheduled", 50)])
            ])
        }
        XCTAssertEqual(catalog.populatedSections.map(\.id), ["local/codex/", "local/hermes/late", "local/hermes/paused"])
        XCTAssertTrue(catalog.unavailableHosts.isEmpty)
    }

    @MainActor func testScheduleFiltersUseCurrentStateThenLastResult() async {
        let catalog = CronCatalog()
        func job(_ id: String, _ state: String, _ result: String, _ next: Double? = nil) -> ScheduleEntry {
            .init(id: id, name: id, schedule: "", state: state, next: next, last: nil, timezone: "", result: result)
        }
        await catalog.refresh([.init(connection: nil, connected: true)]) { _ in
            .init(version: 1, groups: [
                .init(provider: "hermes", profile: "default", status: "ok", more: false, rows: [
                    job("old-failure", "scheduled", "error", 5),
                    job("active-later", "scheduled", "ok", 30),
                    job("paused-last-failure", "paused", "failed"),
                    job("completed", "completed", "ok"),
                    job("completed-with-failure", "completed", "failed"),
                    job("unexpected", "", "")
                ]),
                .init(provider: "codex", profile: "", status: "ok", more: false, rows: [
                    job("active-sooner", "running", "failed", 20),
                    job("explicit-failure", "failed", ""),
                    job("disabled", "disabled", "")
                ])
            ])
        }
        func IDs(_ filter: ScheduleFilter) -> [String] {
            catalog.filter = filter
            return catalog.filteredSections.flatMap { $0.rows.map(\.id) }
        }
        XCTAssertEqual(IDs(.all).count, 9)
        XCTAssertEqual(IDs(.active), ["active-sooner", "active-later"], "Filtering recalculates the next matching run across hosts")
        XCTAssertEqual(Set(IDs(.attention)), ["old-failure", "explicit-failure", "completed-with-failure"])
        XCTAssertEqual(Set(IDs(.paused)), ["paused-last-failure", "disabled"])
        XCTAssertEqual(IDs(.completed), ["completed"])
        XCTAssertEqual(catalog.filteredSections.map(\.provider), ["hermes"])
        XCTAssertEqual(catalog.populatedSections.count, 2, "A UI filter must not delete source records")
    }

    @MainActor func testCompletelyTruncatedSourcesRemainVisibleAsIncompleteAcrossFilters() async {
        let catalog = CronCatalog()
        await catalog.refresh([.init(connection: nil, connected: true)]) { _ in
            .init(version: 1, groups: [
                .init(provider: "codex", profile: "", status: "ok", more: true, rows: []),
                .init(provider: "hermes", profile: "default", status: "ok", more: true, rows: [])
            ])
        }
        for filter in ScheduleFilter.allCases {
            catalog.filter = filter
            XCTAssertTrue(catalog.filteredSections.isEmpty)
            XCTAssertEqual(catalog.truncatedHosts, [L10n.tr("crons.local")])
            XCTAssertTrue(catalog.unavailableHosts.isEmpty)
        }
    }

    func testSavedSSHReaderCanFallBackWithoutHermesAndRejectsUnsafeHost() throws {
        let args = try RemoteHermesSetupClient.arguments(host: "demo", pythonPath: "~/missing/venv/bin/python", source: "print(1)", standalone: true)
        XCTAssertTrue(args.contains("StrictHostKeyChecking=yes"))
        XCTAssertTrue(args.contains("ClearAllForwardings=yes"))
        XCTAssertTrue(args.last?.contains("command -v python3") == true)
        XCTAssertTrue(args.last?.contains(" -I -B -c ") == true)
        XCTAssertThrowsError(try RemoteHermesSetupClient.arguments(host:"-invalid",pythonPath:"/python",source:"",standalone:true))
    }

    @MainActor func testRenderCronShowcase() async throws {
        guard let path = ProcessInfo.processInfo.environment["SI_NOTCH_CRON_SHOWCASE"] else { return }
        let preferences = UserDefaults.standard
        let oldArguments = preferences.volatileDomain(forName: UserDefaults.argumentDomain)
        preferences.setVolatileDomain(oldArguments.merging(["appLanguage": "ru", "cronSortByName": false]) { _, new in new },
                                      forName: UserDefaults.argumentDomain)
        defer { preferences.setVolatileDomain(oldArguments, forName: UserDefaults.argumentDomain) }
        let suite = "si-notch-cron-showcase-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults)
        defer { model.shutdown() }
        model.selectTab(.crons)
        model.expanded = false // No reads of real sources.
        model.expandedPanelWidth = 680
        model.expandedPanelHeight = 530
        var remote = RemoteSSHConnection(name: "Lane")
        remote.profiles = [.init(id: "demo", home: "/fixture", displayName: "Research",
                                 enabled: true, showSessionText: false, pluginInstalled: true, connectionId: nil)]
        let date = ISO8601DateFormatter()
        let local = SchedulePayload(version: 1, groups: [
            .init(provider: "codex", profile: "", status: "ok", more: false, rows: [
                .init(id: "demo-build", name: "Прогнать тесты перед релизом", schedule: "0 9 * * 1-5", state: "running",
                      next: date.date(from: "2026-12-08T06:00:00Z")?.timeIntervalSince1970, last: nil, timezone: "Europe/Moscow", result: ""),
                .init(id: "demo-pr", name: "Собрать утренний обзор PR", schedule: "30 10 * * 1-5", state: "scheduled",
                      next: date.date(from: "2026-12-08T07:30:00Z")?.timeIntervalSince1970, last: nil, timezone: "Europe/Moscow", result: ""),
                .init(id: "demo-link", name: "Проверка ссылок в документации", schedule: "0 18 * * 1-5", state: "scheduled",
                      next: date.date(from: "2026-12-08T15:00:00Z")?.timeIntervalSince1970,
                      last: date.date(from: "2026-12-07T15:00:00Z")?.timeIntervalSince1970,
                      timezone: "Europe/Moscow", result: "error")
            ]),
            .init(provider: "hermes", profile: "empty", status: "empty", more: false, rows: [])
        ])
        let lane = SchedulePayload(version: 1, groups: [
            .init(provider: "codex", profile: "", status: "empty", more: false, rows: []),
            .init(provider: "hermes", profile: "demo", status: "ok", more: false, rows: [
                .init(id: "demo-ai", name: "Отобрать свежие AI-исследования", schedule: "0 20 * * 1-5", state: "scheduled",
                      next: date.date(from: "2026-12-08T17:00:00Z")?.timeIntervalSince1970, last: nil, timezone: "Europe/Moscow", result: ""),
                .init(id: "demo-archive", name: "Сводка по ночным бэкапам", schedule: "15 7 * * *", state: "paused",
                      next: nil, last: nil, timezone: "Europe/Moscow", result: ""),
                .init(id: "demo-index", name: "Обновить индекс заметок", schedule: "8 декабря, 06:30", state: "completed",
                      next: nil, last: date.date(from: "2026-12-08T03:30:00Z")?.timeIntervalSince1970,
                      timezone: "Europe/Moscow", result: "ok")
            ])
        ])
        await model.cronCatalog.refresh([.init(connection: nil, connected: true), .init(connection: remote, connected: true)]) {
            $0 == nil ? local : lane
        }
        let sections = model.cronCatalog.populatedSections
        XCTAssertEqual(sections.map(\.provider), ["codex", "hermes"])
        XCTAssertEqual(sections.map(\.runningCount), [1, 0])
        model.cronCatalog.expanded = Set(sections.map(\.id))
        let base = URL(fileURLWithPath: path)
        let expected: [(ScheduleFilter, Int, CGFloat)] = [
            (.all, 6, 720), (.active, 3, 500), (.attention, 1, 310),
            (.paused, 1, 275), (.completed, 1, 295)
        ]
        for (index, (filter, count, height)) in expected.enumerated() {
            model.cronCatalog.filter = filter
            XCTAssertEqual(model.cronCatalog.filteredSections.flatMap(\.rows).count, count)
            model.expandedPanelHeight = height
            let rect = NSRect(x: 0, y: 0, width: 680, height: height)
            let view = NSHostingView(rootView: IslandView(model: model).frame(width: rect.width, height: rect.height))
            let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = view
            defer { window.close() }
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width) * 2,
                pixelsHigh: Int(rect.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = rect.size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try image.write(to: base.deletingLastPathComponent().appendingPathComponent("SI-Notch-Crons-0\(index+1)-\(filter.rawValue).png"))
        }
    }

    @MainActor func testRenderExpandedAndCollapsedNotchFromSyntheticSchedules() async throws {
        let suite = "si-notch-cron-qa-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let model = AppModel(defaults:defaults)
        defer { model.shutdown() }
        model.selectTab(.crons)
        XCTAssertEqual(model.tab,.crons)
        // The snapshot is a full-width static surface, not a live panel.
        // Suppress connection reads and avoid a real gateway, IPC, or any auth flow.
        model.expanded=false
        model.expandedPanelWidth=680
        model.expandedPanelHeight=400
        await model.cronCatalog.refresh([.init(connection:nil,connected:true)],fetch:{ _ in Self.fixture })
        func render(_ name:String) throws -> Data {
            let view=NSHostingView(rootView:IslandView(model:model).frame(width:680,height:400))
            let window=NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:400),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false
            window.contentView=view
            defer { window.close() }
            view.layoutSubtreeIfNeeded()
            let bitmap=try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:view.bounds))
            view.cacheDisplay(in:view.bounds,to:bitmap)
            let png=try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
            if let dir=ProcessInfo.processInfo.environment["SI_NOTCH_CRON_QA_OUTPUT"] {
                try png.write(to:URL(fileURLWithPath:dir,isDirectory:true).appendingPathComponent(name+".png"))
            }
            return png
        }
        let collapsed=try render("collapsed")
        model.cronCatalog.expanded=["local/codex/","local/hermes/research","local/hermes/offline-demo"]
        let expanded=try render("expanded")
        XCTAssertNotEqual(expanded,collapsed)
        model.selectTab(.agents)
        XCTAssertEqual(model.tab,.agents)
        model.selectTab(.sessions)
        XCTAssertEqual(model.tab,.sessions)
    }
}
