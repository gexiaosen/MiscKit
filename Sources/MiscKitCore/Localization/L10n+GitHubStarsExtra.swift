import Foundation

// MARK: - GitHub Stars extra localization (generated from Localizable.xcstrings)
public extension L10n.GitHubStars {
    static var directLabel: String { L10n.tr("tools.githubStars.directLabel") }
    static func searchAction(_ p0: String) -> String { L10n.format("tools.githubStars.searchAction", p0) }
    static func searchViewAll(_ p0: Int) -> String { L10n.format("tools.githubStars.searchViewAll", Int64(p0)) }
    static var navStars: String { L10n.tr("github.nav.stars") }
    static var navTags: String { L10n.tr("github.nav.tags") }
    static var navReleases: String { L10n.tr("github.nav.releases") }
    static var navSettings: String { L10n.tr("github.nav.settings") }
    static var forceFullSync: String { L10n.tr("github.header.forceFullSync") }
    static var checkRateLimit: String { L10n.tr("github.header.checkRateLimit") }
    static var back: String { L10n.tr("github.header.back") }
    static var previousRepo: String { L10n.tr("github.header.previousRepo") }
    static var nextRepo: String { L10n.tr("github.header.nextRepo") }
    static var commandPalette: String { L10n.tr("github.header.commandPalette") }
    static func syncSummaryFormat(_ p0: Int, _ p1: Int, _ p2: Int) -> String { L10n.format("github.sync.summary", Int64(p0), Int64(p1), Int64(p2)) }
    static var syncSummaryUpToDate: String { L10n.tr("github.sync.upToDate") }
    static var syncModeSmart: String { L10n.tr("github.sync.modeSmart") }
    static var syncModeIncremental: String { L10n.tr("github.sync.modeIncremental") }
    static var syncModeFull: String { L10n.tr("github.sync.modeFull") }
    static var smartAll: String { L10n.tr("github.smart.all") }
    static var smartTagged: String { L10n.tr("github.smart.tagged") }
    static var smartNoted: String { L10n.tr("github.smart.noted") }
    static var smartSubscribed: String { L10n.tr("github.smart.subscribed") }
    static var smartRecent: String { L10n.tr("github.smart.recent") }
    static func resultCount(_ p0: Int) -> String { L10n.format("github.results.count", Int64(p0)) }
    static func resultFiltered(_ p0: Int, _ p1: Int) -> String { L10n.format("github.results.filtered", Int64(p0), Int64(p1)) }
    static var filterButton: String { L10n.tr("github.filter.button") }
    static var filterTitle: String { L10n.tr("github.filter.title") }
    static func filterActive(_ p0: Int) -> String { L10n.format("github.filter.active", Int64(p0)) }
    static var filterLanguages: String { L10n.tr("github.filter.languages") }
    static var filterTopics: String { L10n.tr("github.filter.topics") }
    static var filterTopicSearchPlaceholder: String { L10n.tr("github.filter.topicSearchPlaceholder") }
    static var filterTopicEmpty: String { L10n.tr("github.filter.topicEmpty") }
    static func filterTopicTotal(_ p0: Int) -> String { L10n.format("github.filter.topicTotal", Int64(p0)) }
    static var filterAITags: String { L10n.tr("github.filter.aiTags") }
    static var filterPlatforms: String { L10n.tr("github.filter.platforms") }
    static var filterCustomTag: String { L10n.tr("github.filter.customTag") }
    static var filterHasReleases: String { L10n.tr("github.filter.hasReleases") }
    static var filterHasNotes: String { L10n.tr("github.filter.hasNotes") }
    static var filterHasAlias: String { L10n.tr("github.filter.hasAlias") }
    static var filterInvert: String { L10n.tr("github.filter.invert") }
    static var filterClear: String { L10n.tr("github.filter.clear") }
    static var filterMore: String { L10n.tr("github.filter.more") }
    static var filterEmptyFacets: String { L10n.tr("github.filter.emptyFacets") }
    static var sortUpdated: String { L10n.tr("github.sort.updated") }
    static var sortAscending: String { L10n.tr("github.sort.ascending") }
    static var sortDescending: String { L10n.tr("github.sort.descending") }
    static var viewList: String { L10n.tr("github.view.list") }
    static var viewCard: String { L10n.tr("github.view.card") }
    static var batchEnter: String { L10n.tr("github.batch.enter") }
    static var batchExit: String { L10n.tr("github.batch.exit") }
    static var batchSelectPage: String { L10n.tr("github.batch.selectPage") }
    static var batchSelectAll: String { L10n.tr("github.batch.selectAll") }
    static var batchClearSelection: String { L10n.tr("github.batch.clearSelection") }
    static func batchSelected(_ p0: Int) -> String { L10n.format("github.batch.selected", Int64(p0)) }
    static var batchAddTag: String { L10n.tr("github.batch.addTag") }
    static var batchRemoveTag: String { L10n.tr("github.batch.removeTag") }
    static var batchSubscribe: String { L10n.tr("github.batch.subscribe") }
    static var batchUnsubscribe: String { L10n.tr("github.batch.unsubscribe") }
    static var batchNoTags: String { L10n.tr("github.batch.noTags") }
    static var emptyFilteredTitle: String { L10n.tr("github.empty.filteredTitle") }
    static var emptyClearAction: String { L10n.tr("github.empty.clear") }
    static var badgeNew: String { L10n.tr("github.badge.new") }
    static var repoNoSummary: String { L10n.tr("github.repo.noSummary") }
    static var repoFork: String { L10n.tr("github.repo.fork") }
    static var repoNoteLabel: String { L10n.tr("github.repo.noteLabel") }
    static var detailTabOverview: String { L10n.tr("github.detail.tabOverview") }
    static var detailTabReadme: String { L10n.tr("github.detail.tabReadme") }
    static var detailTabNotes: String { L10n.tr("github.detail.tabNotes") }
    static var detailTabReleases: String { L10n.tr("github.detail.tabReleases") }
    static var detailCopyURL: String { L10n.tr("github.detail.copyURL") }
    static var detailBack: String { L10n.tr("github.detail.back") }
    static var detailPrevious: String { L10n.tr("github.detail.previous") }
    static var detailNext: String { L10n.tr("github.detail.next") }
    static var detailNoteBadge: String { L10n.tr("github.detail.noteBadge") }
    static var detailTopics: String { L10n.tr("github.detail.topics") }
    static var detailLoadingReleases: String { L10n.tr("github.detail.loadingReleases") }
    static func detailStats(_ p0: String, _ p1: String) -> String {
        L10n.format("github.detail.stats", p0, p1)
    }
    static var detailCopiedURL: String { L10n.tr("github.detail.copiedURL") }
    static var detailAliasLabel: String { L10n.tr("github.detail.aliasLabel") }
    static var detailAiTitle: String { L10n.tr("github.detail.aiTitle") }
    static var detailAiAnalyze: String { L10n.tr("github.detail.aiAnalyze") }
    static var detailAiReanalyze: String { L10n.tr("github.detail.aiReanalyze") }
    static var detailAiAnalyzing: String { L10n.tr("github.detail.aiAnalyzing") }
    static var detailAiDone: String { L10n.tr("github.detail.aiDone") }
    static var detailAiNotConfigured: String { L10n.tr("github.detail.aiNotConfigured") }
    static var detailAiEmpty: String { L10n.tr("github.detail.aiEmpty") }
    static var detailAiTags: String { L10n.tr("github.detail.aiTags") }
    static var detailAiPlatforms: String { L10n.tr("github.detail.aiPlatforms") }
    static func detailAiAnalyzedAt(_ p0: String) -> String { L10n.format("github.detail.aiAnalyzedAt", p0) }
    static var detailMetadata: String { L10n.tr("github.detail.metadata") }
    static var detailLanguage: String { L10n.tr("github.detail.language") }
    static var detailStars: String { L10n.tr("github.detail.stars") }
    static var detailForks: String { L10n.tr("github.detail.forks") }
    static var detailLicense: String { L10n.tr("github.detail.license") }
    static var detailHomepage: String { L10n.tr("github.detail.homepage") }
    static var detailCreated: String { L10n.tr("github.detail.created") }
    static var detailUpdated: String { L10n.tr("github.detail.updated") }
    static var detailPushed: String { L10n.tr("github.detail.pushed") }
    static var detailStarred: String { L10n.tr("github.detail.starred") }
    static var detailOpenHomepage: String { L10n.tr("github.detail.openHomepage") }
    static var detailSubscription: String { L10n.tr("github.detail.subscription") }
    static var detailSubscribedHint: String { L10n.tr("github.detail.subscribedHint") }
    static var detailLatestRelease: String { L10n.tr("github.detail.latestRelease") }
    static var detailViewReleases: String { L10n.tr("github.detail.viewReleases") }
    static var detailNoReleaseYet: String { L10n.tr("github.detail.noReleaseYet") }
    static var detailNotesPlaceholder: String { L10n.tr("github.detail.notesPlaceholder") }
    static var detailNotesEmpty: String { L10n.tr("github.detail.notesEmpty") }
    static var detailEdit: String { L10n.tr("github.detail.edit") }
    static var detailPreview: String { L10n.tr("github.detail.preview") }
    static var detailSave: String { L10n.tr("github.detail.save") }
    static var detailSavedTime: String { L10n.tr("github.detail.savedTime") }
    static var detailDeleteNote: String { L10n.tr("github.detail.deleteNote") }
    static var detailConfirmDeleteNoteTitle: String { L10n.tr("github.detail.confirmDeleteNoteTitle") }
    static var detailConfirmDeleteNoteMessage: String { L10n.tr("github.detail.confirmDeleteNoteMessage") }
    static var detailUnsaved: String { L10n.tr("github.detail.unsaved") }
    static var detailLoadingReadme: String { L10n.tr("github.detail.loadingReadme") }
    static var detailNoReadme: String { L10n.tr("github.detail.noReadme") }
    static var detailRefresh: String { L10n.tr("github.detail.refresh") }
    static var detailCustomTags: String { L10n.tr("github.detail.customTags") }
    static var detailOpenInGitHub: String { L10n.tr("github.detail.openInGitHub") }
    static var detailOpenReleases: String { L10n.tr("github.detail.openReleases") }
    static var openReleasesOnGitHub: String { L10n.tr("github.detail.openReleasesOnGitHub") }
    static var detailManageTags: String { L10n.tr("github.detail.manageTags") }
    static var detailClone: String { L10n.tr("github.detail.clone") }
    static func detailAnalyzePending(_ p0: Int) -> String { L10n.format("github.detail.analyzePending", Int64(p0)) }
    static var releasesTitle: String { L10n.tr("github.releases.title") }
    static func releasesUnreadCount(_ p0: Int) -> String { L10n.format("github.releases.unreadCount", Int64(p0)) }
    static var releasesCheck: String { L10n.tr("github.releases.check") }
    static func releasesChecking(_ p0: Int, _ p1: Int) -> String { L10n.format("github.releases.checking", Int64(p0), Int64(p1)) }
    static var releasesMarkAllRead: String { L10n.tr("github.releases.markAllRead") }
    static var releasesSubscriptions: String { L10n.tr("github.releases.subscriptions") }
    static var releasesClear: String { L10n.tr("github.releases.clear") }
    static var releasesCleared: String { L10n.tr("github.releases.cleared") }
    static var unstarAction: String { L10n.tr("github.unstar.action") }
    static var unstarConfirmTitle: String { L10n.tr("github.unstar.confirmTitle") }
    static var unstarConfirmAction: String { L10n.tr("github.unstar.confirmAction") }
    static func unstarConfirmMessage(_ p0: String) -> String { L10n.format("github.unstar.confirmMessage", p0) }
    static func unstarDone(_ p0: String) -> String { L10n.format("github.unstar.done", p0) }
    static var unstarForbidden: String { L10n.tr("github.unstar.forbidden") }
    static var releasesConfirmClearTitle: String { L10n.tr("github.releases.confirmClearTitle") }
    static var releasesConfirmClearMessage: String { L10n.tr("github.releases.confirmClearMessage") }
    static var releasesOnlyUnread: String { L10n.tr("github.releases.onlyUnread") }
    static var releasesAllPlatforms: String { L10n.tr("github.releases.allPlatforms") }
    static var releasesEmptyNoSubs: String { L10n.tr("github.releases.emptyNoSubs") }
    static var releasesEmptyNoSubsTitle: String { L10n.tr("github.releases.emptyNoSubsTitle") }
    static var releasesEmptyNoUpdates: String { L10n.tr("github.releases.emptyNoUpdates") }
    static var releasesEmptyNoUpdatesTitle: String { L10n.tr("github.releases.emptyNoUpdatesTitle") }
    static var releasesEmptyFiltered: String { L10n.tr("github.releases.emptyFiltered") }
    static func releasesFailedSome(_ p0: Int) -> String { L10n.format("github.releases.failedSome", Int64(p0)) }
    static var releasesPrerelease: String { L10n.tr("github.releases.prerelease") }
    static var releasesMarkRead: String { L10n.tr("github.releases.markRead") }
    static var releasesMarkUnread: String { L10n.tr("github.releases.markUnread") }
    static var releasesTranslate: String { L10n.tr("github.releases.translate") }
    static var releasesShowOriginal: String { L10n.tr("github.releases.showOriginal") }
    static var releasesTranslating: String { L10n.tr("github.releases.translating") }
    static var releasesOpenOnGitHub: String { L10n.tr("github.releases.openOnGitHub") }
    static var releasesAssets: String { L10n.tr("github.releases.assets") }
    static var releasesNoAssets: String { L10n.tr("github.releases.noAssets") }
    static var releasesDownload: String { L10n.tr("github.releases.download") }
    static func releasesDownloadCount(_ p0: Int) -> String { L10n.format("github.releases.downloadCount", Int64(p0)) }
    static var releasesPublished: String { L10n.tr("github.releases.published") }
    static var releasesOriginal: String { L10n.tr("github.releases.original") }
    static var releasesTranslation: String { L10n.tr("github.releases.translation") }
    static var releasesBodyEmpty: String { L10n.tr("github.releases.bodyEmpty") }
    static var releasesSubscribed: String { L10n.tr("github.releases.subscribed") }
    static var releasesNotSubscribed: String { L10n.tr("github.releases.notSubscribed") }
    static var releasesSubscriptionsTitle: String { L10n.tr("github.releases.subscriptionsTitle") }
    static var releasesSubscriptionsHint: String { L10n.tr("github.releases.subscriptionsHint") }
    static var releasesSubscriptionSearch: String { L10n.tr("github.releases.subscriptionSearch") }
    static func releasesSubscribedCount(_ p0: Int) -> String { L10n.format("github.releases.subscribedCount", Int64(p0)) }
    static var releasesDone: String { L10n.tr("github.releases.done") }
    static var releasesUnsubscribeAll: String { L10n.tr("github.releases.unsubscribeAll") }
    static var releasesUnsubscribeAllConfirmTitle: String { L10n.tr("github.releases.unsubscribeAllConfirmTitle") }
    static var releasesUnsubscribedAll: String { L10n.tr("github.releases.unsubscribedAll") }
    static func releasesUnsubscribeAllConfirmMessage(_ p0: Int) -> String { L10n.format("github.releases.unsubscribeAllConfirmMessage", Int64(p0)) }
    static var releasesFinished: String { L10n.tr("github.releases.finished") }
    static var platformMac: String { L10n.tr("github.platform.mac") }
    static var platformWindows: String { L10n.tr("github.platform.windows") }
    static var platformLinux: String { L10n.tr("github.platform.linux") }
    static var platformIOS: String { L10n.tr("github.platform.ios") }
    static var platformAndroid: String { L10n.tr("github.platform.android") }
    static var platformDocker: String { L10n.tr("github.platform.docker") }
    static var platformWeb: String { L10n.tr("github.platform.web") }
    static var platformCLI: String { L10n.tr("github.platform.cli") }
    static var platformOther: String { L10n.tr("github.platform.other") }
    static var tagsPageTitle: String { L10n.tr("github.tags.title") }
    static var tagsNew: String { L10n.tr("github.tags.new") }
    static func tagsTotal(_ p0: Int) -> String { L10n.format("github.tags.total", Int64(p0)) }
    static var tagsEdit: String { L10n.tr("github.tags.edit") }
    static var tagsName: String { L10n.tr("github.tags.name") }
    static var tagsColor: String { L10n.tr("github.tags.color") }
    static var tagsIcon: String { L10n.tr("github.tags.icon") }
    static var tagsSearch: String { L10n.tr("github.tags.searchPlaceholder") }
    static var tagsFilterAll: String { L10n.tr("github.tags.filterAll") }
    static var tagsFilterUsed: String { L10n.tr("github.tags.filterUsed") }
    static var tagsFilterUnused: String { L10n.tr("github.tags.filterUnused") }
    static var tagsSortUsage: String { L10n.tr("github.tags.sortUsage") }
    static func tagsUsage(_ p0: Int) -> String { L10n.format("github.tags.usage", Int64(p0)) }
    static var tagsEmpty: String { L10n.tr("github.tags.empty") }
    static var tagsEmptyHint: String { L10n.tr("github.tags.emptyHint") }
    static var tagsMoveUp: String { L10n.tr("github.tags.moveUp") }
    static var tagsMoveDown: String { L10n.tr("github.tags.moveDown") }
    static var tagsManageRepos: String { L10n.tr("github.tags.manageRepos") }
    static var tagsRemoveFromAll: String { L10n.tr("github.tags.removeFromAll") }
    static func tagsRemoveFromAllTitle(_ p0: String) -> String { L10n.format("github.tags.removeFromAllTitle", p0) }
    static func tagsRemoveFromAllMessage(_ p0: Int) -> String { L10n.format("github.tags.removeFromAllMessage", Int64(p0)) }
    static func tagsAssignTitle(_ p0: String) -> String { L10n.format("github.tags.assignTitle", p0) }
    static var tagsAssignHint: String { L10n.tr("github.tags.assignHint") }
    static var tagsApply: String { L10n.tr("github.tags.apply") }
    static func tagsDeleteConfirm(_ p0: String) -> String { L10n.format("github.tags.deleteConfirm", p0) }
    static func tagsDeleteConfirmMessage(_ p0: Int) -> String { L10n.format("github.tags.deleteConfirmMessage", Int64(p0)) }
    static var tagsSaved: String { L10n.tr("github.tags.saved") }
    static var tagsNoneSelected: String { L10n.tr("github.tags.noneSelected") }
    static var tagsColorDefault: String { L10n.tr("github.tags.colorDefault") }
    static var tagsColorGraphite: String { L10n.tr("github.tags.colorGraphite") }
    static var tagsColorBlue: String { L10n.tr("github.tags.colorBlue") }
    static var tagsColorIndigo: String { L10n.tr("github.tags.colorIndigo") }
    static var tagsColorTeal: String { L10n.tr("github.tags.colorTeal") }
    static var tagsColorCyan: String { L10n.tr("github.tags.colorCyan") }
    static var tagsColorGreen: String { L10n.tr("github.tags.colorGreen") }
    static var tagsColorAmber: String { L10n.tr("github.tags.colorAmber") }
    static var tagsColorViolet: String { L10n.tr("github.tags.colorViolet") }
    static var tagsColorPink: String { L10n.tr("github.tags.colorPink") }
    static var tagsIconNone: String { L10n.tr("github.tags.iconNone") }
    static var tagsSymbolStar: String { L10n.tr("github.tags.symbol.star") }
    static var tagsSymbolBookmark: String { L10n.tr("github.tags.symbol.bookmark") }
    static var tagsSymbolTag: String { L10n.tr("github.tags.symbol.tag") }
    static var tagsSymbolFolder: String { L10n.tr("github.tags.symbol.folder") }
    static var tagsSymbolBolt: String { L10n.tr("github.tags.symbol.bolt") }
    static var tagsSymbolFlag: String { L10n.tr("github.tags.symbol.flag") }
    static var tagsSymbolHeart: String { L10n.tr("github.tags.symbol.heart") }
    static var tagsSymbolBook: String { L10n.tr("github.tags.symbol.book") }
    static var tagsSymbolWrench: String { L10n.tr("github.tags.symbol.wrench") }
    static var tagsSymbolTerminal: String { L10n.tr("github.tags.symbol.terminal") }
    static var tagsSymbolCloud: String { L10n.tr("github.tags.symbol.cloud") }
    static var tagsSymbolBox: String { L10n.tr("github.tags.symbol.box") }
    static var tagsSymbolSparkles: String { L10n.tr("github.tags.symbol.sparkles") }
    static var tagsSymbolCube: String { L10n.tr("github.tags.symbol.cube") }
    static var tagsSymbolTray: String { L10n.tr("github.tags.symbol.tray") }
    static var tokenHelpShow: String { L10n.tr("github.connect.tokenHelpShow") }
    static var tokenHelpHide: String { L10n.tr("github.connect.tokenHelpHide") }
    static var tokenHelpDetails: String { L10n.tr("github.connect.tokenHelpDetails") }
    static var settingsTitle: String { L10n.tr("github.settings.title") }
    static var settingsFollowApp: String { L10n.tr("github.settings.followApp") }
    static var settingsSectionSync: String { L10n.tr("github.settings.sectionSync") }
    static var settingsSectionDisplay: String { L10n.tr("github.settings.sectionDisplay") }
    static var settingsSectionAI: String { L10n.tr("github.settings.sectionAI") }
    static var settingsSectionReleases: String { L10n.tr("github.settings.sectionReleases") }
    static var settingsSectionData: String { L10n.tr("github.settings.sectionData") }
    static var settingsSyncMode: String { L10n.tr("github.settings.syncMode") }
    static var settingsSyncModeHint: String { L10n.tr("github.settings.syncModeHint") }
    static var settingsFullSyncInterval: String { L10n.tr("github.settings.fullSyncInterval") }
    static func settingsDays(_ p0: Int) -> String { L10n.format("github.settings.fullSyncIntervalUnit", Int64(p0)) }
    static var settingsAutoSyncOnOpen: String { L10n.tr("github.settings.autoSyncOnOpen") }
    static var settingsSyncIntervalHours: String { L10n.tr("github.settings.syncIntervalHours") }
    static var settingsSyncNow: String { L10n.tr("github.settings.syncNow") }
    static var settingsLastSyncSummary: String { L10n.tr("github.settings.lastSyncSummary") }
    static var settingsItemsPerPage: String { L10n.tr("github.settings.itemsPerPage") }
    static var settingsItemsAll: String { L10n.tr("github.settings.itemsAll") }
    static var settingsDefaultView: String { L10n.tr("github.settings.defaultView") }
    static var settingsDefaultSort: String { L10n.tr("github.settings.defaultSort") }
    static var settingsDefaultSortAscending: String { L10n.tr("github.settings.defaultSortAscending") }
    static var settingsAutoCheckReleases: String { L10n.tr("github.settings.autoCheckReleases") }
    static var settingsAutoCheckReleasesHint: String { L10n.tr("github.settings.autoCheckReleasesHint") }
    static var settingsAutoAnalyze: String { L10n.tr("github.settings.autoAnalyze") }
    static var settingsAutoAnalyzeHint: String { L10n.tr("github.settings.autoAnalyzeHint") }
    static var settingsAIBaseURL: String { L10n.tr("github.settings.aiBaseURL") }
    static var settingsAIBaseURLPlaceholder: String { L10n.tr("github.settings.aiBaseURLPlaceholder") }
    static var settingsAIModel: String { L10n.tr("github.settings.aiModel") }
    static var settingsAIModelPlaceholder: String { L10n.tr("github.settings.aiModelPlaceholder") }
    static var settingsAILoadModels: String { L10n.tr("github.settings.aiLoadModels") }
    static var settingsAILoadingModels: String { L10n.tr("github.settings.aiLoadingModels") }
    static func settingsAIModelsLoaded(_ p0: Int) -> String { L10n.format("github.settings.aiModelsLoaded", Int64(p0)) }
    static var settingsAIKey: String { L10n.tr("github.settings.aiKey") }
    static var settingsAIKeyPlaceholder: String { L10n.tr("github.settings.aiKeyPlaceholder") }
    static var settingsAIKeyStored: String { L10n.tr("github.settings.aiKeyStored") }
    static var settingsAIKeyNotStored: String { L10n.tr("github.settings.aiKeyNotStored") }
    static var settingsAISaveKey: String { L10n.tr("github.settings.aiSaveKey") }
    static var settingsAIRemoveKey: String { L10n.tr("github.settings.aiRemoveKey") }
    static var settingsAIKeySaved: String { L10n.tr("github.settings.aiKeySaved") }
    static var settingsAIKeySaveFailed: String { L10n.tr("github.settings.aiKeySaveFailed") }
    static var settingsAIKeyRemoved: String { L10n.tr("github.settings.aiKeyRemoved") }
    static var settingsAIThinking: String { L10n.tr("github.settings.aiThinking") }
    static var settingsAIConcurrency: String { L10n.tr("github.settings.aiConcurrency") }
    static var settingsAICustomPrompt: String { L10n.tr("github.settings.aiCustomPrompt") }
    static var settingsAICustomPromptHint: String { L10n.tr("github.settings.aiCustomPromptHint") }
    static var settingsAICustomPromptPlaceholder: String { L10n.tr("github.settings.aiCustomPromptPlaceholder") }
    static func settingsAIAnalyzePending(_ p0: Int) -> String { L10n.format("github.settings.aiAnalyzePending", Int64(p0)) }
    static var settingsAIConfigured: String { L10n.tr("github.settings.aiConfigured") }
    static var settingsAINotConfigured: String { L10n.tr("github.settings.aiNotConfigured") }
    static var settingsDebugLogging: String { L10n.tr("github.settings.debugLogging") }
    static var settingsRateLimitUnknown: String { L10n.tr("github.settings.rateLimitUnknown") }
    static func settingsRateLimit(_ p0: Int, _ p1: Int, _ p2: String) -> String { L10n.format("github.settings.rateLimit", Int64(p0), Int64(p1), p2) }
    static var settingsClearReleaseCache: String { L10n.tr("github.settings.clearReleaseCache") }
    static var settingsExportData: String { L10n.tr("github.settings.exportData") }
    static var settingsImportData: String { L10n.tr("github.settings.importData") }
    static var settingsBackupNote: String { L10n.tr("github.settings.backupNote") }
    static var settingsExported: String { L10n.tr("github.settings.exported") }
    static func settingsImported(_ p0: Int) -> String { L10n.format("github.settings.imported", Int64(p0)) }
    static var settingsImportConfirmTitle: String { L10n.tr("github.settings.importConfirmTitle") }
    static func settingsImportConfirmMessage(_ p0: Int) -> String { L10n.format("github.settings.importConfirmMessage", Int64(p0)) }
    static var settingsImportInvalid: String { L10n.tr("github.settings.importInvalid") }
    static var settingsImportDone: String { L10n.tr("github.settings.importDone") }
    static var settingsAutoAnalyzeConfirmTitle: String { L10n.tr("github.settings.autoAnalyzeConfirmTitle") }
    static func settingsAutoAnalyzeConfirmMessage(_ p0: Int) -> String { L10n.format("github.settings.autoAnalyzeConfirmMessage", Int64(p0)) }
    static var settingsAutoAnalyzeConfirmAction: String { L10n.tr("github.settings.autoAnalyzeConfirmAction") }
    static var settingsLater: String { L10n.tr("github.settings.later") }
    static var paletteTitle: String { L10n.tr("github.palette.title") }
    static var palettePlaceholder: String { L10n.tr("github.palette.placeholder") }
    static var paletteSectionActions: String { L10n.tr("github.palette.sectionActions") }
    static var paletteSectionPages: String { L10n.tr("github.palette.sectionPages") }
    static var paletteSectionRepos: String { L10n.tr("github.palette.sectionRepos") }
    static var paletteEmpty: String { L10n.tr("github.palette.empty") }
    static var paletteCmdSync: String { L10n.tr("github.palette.cmdSync") }
    static var paletteCmdForceFull: String { L10n.tr("github.palette.cmdForceFull") }
    static var paletteCmdCheckReleases: String { L10n.tr("github.palette.cmdCheckReleases") }
    static var paletteCmdMarkAllRead: String { L10n.tr("github.palette.cmdMarkAllRead") }
    static var paletteCmdToggleBatch: String { L10n.tr("github.palette.cmdToggleBatch") }
    static var paletteCmdToggleView: String { L10n.tr("github.palette.cmdToggleView") }
    static var paletteCmdClearFilters: String { L10n.tr("github.palette.cmdClearFilters") }
    static var paletteCmdTagsPage: String { L10n.tr("github.palette.cmdTagsPage") }
    static var paletteCmdReleasesPage: String { L10n.tr("github.palette.cmdReleasesPage") }
    static var paletteCmdSettingsPage: String { L10n.tr("github.palette.cmdSettingsPage") }
    static var paletteCmdStarsPage: String { L10n.tr("github.palette.cmdStarsPage") }
    static var paletteCmdFilter: String { L10n.tr("github.palette.cmdFilter") }
    static func paletteCmdAnalyzePending(_ p0: Int) -> String { L10n.format("github.palette.cmdAnalyzePending", Int64(p0)) }
    static var paletteCmdSubscriptions: String { L10n.tr("github.palette.cmdSubscriptions") }
    static var shortcutsHint: String { L10n.tr("github.shortcuts.hint") }
    static var noticeCopied: String { L10n.tr("github.notice.copied") }

    static func aiError(_ error: GitHubAIError) -> String {
        switch error {
        case .notConfigured:
            return L10n.tr("github.ai.error.notConfigured")
        case .missingToken:
            return L10n.tr("github.ai.error.missingToken")
        case .cooldown(let seconds):
            return L10n.format("github.ai.error.cooldown", Int64(seconds))
        case .invalidEndpoint:
            return L10n.tr("github.ai.error.invalidEndpoint")
        case .unauthorized:
            return L10n.tr("github.ai.error.unauthorized")
        case .rateLimited:
            return L10n.tr("github.ai.error.rateLimited")
        case .server(let code):
            return L10n.format("github.ai.error.server", Int64(code))
        case .invalidResponse:
            return L10n.tr("github.ai.error.invalidResponse")
        case .cancelled:
            return L10n.tr("github.ai.error.cancelled")
        case .keychain:
            return L10n.tr("github.ai.error.keychain")
        case .network(let detail):
            return L10n.format("github.ai.error.network", detail)
        }
    }
}


public extension L10n.Tools.GitHubStars {
    static var directLabel: String { L10n.tr("tools.githubStars.directLabel") }
    static func searchAction(_ query: String) -> String {
        L10n.format("tools.githubStars.searchAction", query)
    }
    static func searchViewAll(_ count: Int) -> String {
        L10n.format("tools.githubStars.searchViewAll", Int64(count))
    }
}
