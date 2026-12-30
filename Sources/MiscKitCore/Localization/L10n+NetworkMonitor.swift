import Foundation

// MARK: - 流量监控本地化（键集中在 Localizable.xcstrings 的 tools.networkMonitor.* / networkMonitor.*）

public extension L10n.Tools {
    enum NetworkMonitor {
        public static var title: String { L10n.tr("tools.networkMonitor.title") }
        public static var titleRow: String { L10n.tr("tools.networkMonitor.titleRow") }
        public static var subtitle: String { L10n.tr("tools.networkMonitor.subtitle") }
        public static var entry: String { L10n.tr("tools.networkMonitor.entry") }
        public static func todayUsage(down: String, up: String) -> String {
            L10n.format("tools.networkMonitor.todayUsage", down, up)
        }
    }
}

public extension L10n {
    enum NetworkMonitor {
        public enum App {
            public static var other: String { L10n.tr("networkMonitor.app.other") }
            public static var unrecorded: String { L10n.tr("networkMonitor.app.unrecorded") }
            public static var system: String { L10n.tr("networkMonitor.app.system") }
            public static var unknownProcess: String { L10n.tr("networkMonitor.app.unknownProcess") }
        }

        public enum Database {
            public static func openFailed(_ path: String) -> String {
                L10n.format("networkMonitor.database.openFailed", path)
            }
        }

        public enum Period {
            public static var today: String { L10n.tr("networkMonitor.period.today") }
            public static var yesterday: String { L10n.tr("networkMonitor.period.yesterday") }
            public static var last7: String { L10n.tr("networkMonitor.period.last7") }
            public static var last30: String { L10n.tr("networkMonitor.period.last30") }
            public static var sinceBoot: String { L10n.tr("networkMonitor.period.sinceBoot") }
            public static var all: String { L10n.tr("networkMonitor.period.all") }
            public static var pickDate: String { L10n.tr("networkMonitor.period.pickDate") }
        }

        public enum Totals {
            public static var today: String { L10n.tr("networkMonitor.totals.today") }
            public static var sinceBoot: String { L10n.tr("networkMonitor.totals.sinceBoot") }
            public static var all: String { L10n.tr("networkMonitor.totals.all") }
        }

        public enum Format {
            public static func days(_ d: Int) -> String { L10n.format("networkMonitor.format.days", Int64(d)) }
            public static func daysHours(_ d: Int, _ h: Int) -> String { L10n.format("networkMonitor.format.daysHours", Int64(d), Int64(h)) }
            public static func hours(_ h: Int) -> String { L10n.format("networkMonitor.format.hours", Int64(h)) }
            public static func hoursMinutes(_ h: Int, _ m: Int) -> String { L10n.format("networkMonitor.format.hoursMinutes", Int64(h), Int64(m)) }
            public static func minutes(_ m: Int) -> String { L10n.format("networkMonitor.format.minutes", Int64(m)) }
        }

        public enum Header {
            public static var download: String { L10n.tr("networkMonitor.header.download") }
            public static var upload: String { L10n.tr("networkMonitor.header.upload") }
            public static var active: String { L10n.tr("networkMonitor.header.active") }
            public static var activeEmpty: String { L10n.tr("networkMonitor.header.activeEmpty") }
            public static var sparkline: String { L10n.tr("networkMonitor.header.sparkline") }
            public static var todayTotal: String { L10n.tr("networkMonitor.header.todayTotal") }
            public static var unavailable: String { L10n.tr("networkMonitor.header.unavailable") }
        }

        public enum Page {
            public static var rank: String { L10n.tr("networkMonitor.page.rank") }
            public static var curve: String { L10n.tr("networkMonitor.page.curve") }
            public static var month: String { L10n.tr("networkMonitor.page.month") }
        }

        public enum Rank {
            public static var total: String { L10n.tr("networkMonitor.rank.total") }
            public static var download: String { L10n.tr("networkMonitor.rank.download") }
            public static var upload: String { L10n.tr("networkMonitor.rank.upload") }
            public static var empty: String { L10n.tr("networkMonitor.rank.empty") }
            public static var emptyHint: String { L10n.tr("networkMonitor.rank.emptyHint") }
            public static var dateLabel: String { L10n.tr("networkMonitor.rank.dateLabel") }
            public static var processes: String { L10n.tr("networkMonitor.rank.processes") }
            public static func processesCount(_ count: Int) -> String { L10n.format("networkMonitor.rank.processesCount", Int64(count)) }
            public static var hourly: String { L10n.tr("networkMonitor.rank.hourly") }
            public static var otherDetail: String { L10n.tr("networkMonitor.rank.otherDetail") }
            public static var unrecordedDetail: String { L10n.tr("networkMonitor.rank.unrecordedDetail") }
            public static var noProcesses: String { L10n.tr("networkMonitor.rank.noProcesses") }
            public static var appList: String { L10n.tr("networkMonitor.rank.appList") }
        }

        public enum Curve {
            public static var hour: String { L10n.tr("networkMonitor.curve.hour") }
            public static var sixHours: String { L10n.tr("networkMonitor.curve.sixHours") }
            public static var day: String { L10n.tr("networkMonitor.curve.day") }
            public static var peak: String { L10n.tr("networkMonitor.curve.peak") }
            public static var average: String { L10n.tr("networkMonitor.curve.average") }
            public static var total: String { L10n.tr("networkMonitor.curve.total") }
            public static var download: String { L10n.tr("networkMonitor.curve.download") }
            public static var upload: String { L10n.tr("networkMonitor.curve.upload") }
            public static var empty: String { L10n.tr("networkMonitor.curve.empty") }
            public static func selected(time: String, total: String) -> String {
                L10n.format("networkMonitor.curve.selected", time, total)
            }
            public static func selectedDetail(down: String, up: String) -> String {
                L10n.format("networkMonitor.curve.selectedDetail", down, up)
            }
            public static var activeApps: String { L10n.tr("networkMonitor.curve.activeApps") }
            public static var noAppDetail: String { L10n.tr("networkMonitor.curve.noAppDetail") }
        }

        public enum Month {
            public static var total: String { L10n.tr("networkMonitor.month.total") }
            public static var dailyAverage: String { L10n.tr("networkMonitor.month.dailyAverage") }
            public static var change: String { L10n.tr("networkMonitor.month.change") }
            public static var empty: String { L10n.tr("networkMonitor.month.empty") }
            public static var topApps: String { L10n.tr("networkMonitor.month.topApps") }
            public static var perDay: String { L10n.tr("networkMonitor.month.perDay") }
            public static var previousMonth: String { L10n.tr("networkMonitor.month.previousMonth") }
            public static var nextMonth: String { L10n.tr("networkMonitor.month.nextMonth") }
        }

        public enum Settings {
            public static var menuBarSection: String { L10n.tr("networkMonitor.settings.menuBarSection") }
            public static var menuBarToggle: String { L10n.tr("networkMonitor.settings.menuBarToggle") }
            public static var menuBarHint: String { L10n.tr("networkMonitor.settings.menuBarHint") }
            public static var arrowsToggle: String { L10n.tr("networkMonitor.settings.arrowsToggle") }
            public static var notifySection: String { L10n.tr("networkMonitor.settings.notifySection") }
            public static var notifyToggle: String { L10n.tr("networkMonitor.settings.notifyToggle") }
            public static var notifyHint: String { L10n.tr("networkMonitor.settings.notifyHint") }
            public static var dataSection: String { L10n.tr("networkMonitor.settings.dataSection") }
            public static var databaseSize: String { L10n.tr("networkMonitor.settings.databaseSize") }
            public static var clear: String { L10n.tr("networkMonitor.settings.clear") }
            public static var clearConfirmTitle: String { L10n.tr("networkMonitor.settings.clearConfirmTitle") }
            public static var clearConfirmMessage: String { L10n.tr("networkMonitor.settings.clearConfirmMessage") }
            public static var clearConfirmAction: String { L10n.tr("networkMonitor.settings.clearConfirmAction") }
            public static var cleared: String { L10n.tr("networkMonitor.settings.cleared") }
            public static func clearFailed(_ detail: String) -> String {
                L10n.format("networkMonitor.settings.clearFailed", detail)
            }
            public static var notRunning: String { L10n.tr("networkMonitor.settings.notRunning") }
            public static var unavailable: String { L10n.tr("networkMonitor.settings.unavailable") }
            public static func startFailed(_ detail: String) -> String {
                L10n.format("networkMonitor.settings.startFailed", detail)
            }
            public static var retainedHint: String { L10n.tr("networkMonitor.settings.retainedHint") }
        }

        public enum Notify {
            public static func title(_ app: String) -> String {
                L10n.format("networkMonitor.notify.title", app)
            }
        }

        public enum MenuBar {
            public static var accessibility: String { L10n.tr("networkMonitor.menuBar.accessibility") }
            public static func tooltip(down: String, up: String) -> String {
                L10n.format("networkMonitor.menuBar.tooltip", down, up)
            }
        }
    }
}