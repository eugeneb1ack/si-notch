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
        catalog.expanded.insert(first.id)
        await catalog.refresh([local],fetch:{ _ in Self.fixture })
        XCTAssertEqual(catalog.expanded,[first.id])
        XCTAssertFalse(catalog.sections.contains { $0.host=="Test host" })
        // A remote packet cannot invent profiles outside the selected connector.
        await catalog.refresh([.init(connection:remote,connected:true)],fetch:{ _ in Self.fixture })
        XCTAssertEqual(catalog.sections.count,2)
        XCTAssertTrue(catalog.sections.allSatisfy { $0.status=="unavailable" && $0.rows.isEmpty })
    }

    func testSavedSSHReaderCanFallBackWithoutHermesAndRejectsUnsafeHost() throws {
        let args = try RemoteHermesSetupClient.arguments(host: "demo", pythonPath: "~/missing/venv/bin/python", source: "print(1)", standalone: true)
        XCTAssertTrue(args.contains("StrictHostKeyChecking=yes"))
        XCTAssertTrue(args.contains("ClearAllForwardings=yes"))
        XCTAssertTrue(args.last?.contains("command -v python3") == true)
        XCTAssertTrue(args.last?.contains(" -I -B -c ") == true)
        XCTAssertThrowsError(try RemoteHermesSetupClient.arguments(host:"-invalid",pythonPath:"/python",source:"",standalone:true))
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
