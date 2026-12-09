import Foundation

/// The CI write actions' strings (keys `code.write.*`).
enum CodeCIActionsCopy {

    // MARK: Buttons

    static let restartFailed = String(localized: "code.write.restartFailed", defaultValue: "Restart Failed",
                                      comment: "Code navigation: button that runs the failed jobs of a CI run again.")
    static let restartAll = String(localized: "code.write.restartAll", defaultValue: "Restart All",
                                   comment: "Code navigation: button that runs every job of a CI run again.")
    static let cancelRun = String(localized: "code.write.cancelRun", defaultValue: "Cancel Run",
                                  comment: "Code navigation: button (and its confirmation) that stops a CI run that is queued or running.")
    static let keepRunning = String(localized: "code.write.keepRunning", defaultValue: "Keep Running",
                                    comment: "Code navigation: closes the Cancel Run confirmation without cancelling the CI run.")
    static let cancel = String(localized: "Cancel")
    static let notNow = String(localized: "Not Now")
    static let updateToken = AccountWizardMethod.accessToken.reconnectTitle

    // MARK: Confirmations

    static let restartFailedTitle = String(localized: "code.write.confirm.restartFailed.title", defaultValue: "Restart the failed jobs?",
                                           comment: "Code navigation: title of the confirmation before restarting a CI run's failed jobs.")
    static let restartFailedStagesTitle = String(localized: "code.write.confirm.restartFailedStages.title", defaultValue: "Restart the failed stages?",
                                                 comment: "Code navigation, Azure DevOps: title of the confirmation before restarting a run's failed stages.")
    static let restartAllTitle = String(localized: "code.write.confirm.restartAll.title", defaultValue: "Restart every job?",
                                        comment: "Code navigation: title of the confirmation before restarting every job of a CI run.")
    static let restartAllButton = String(localized: "code.write.confirm.restartAll.button", defaultValue: "Restart All Jobs",
                                         comment: "Code navigation: confirms restarting every job of a CI run.")
    static let cancelTitle = String(localized: "code.write.confirm.cancel.title", defaultValue: "Cancel this run?",
                                    comment: "Code navigation: title of the confirmation before cancelling a CI run.")
    static let restartFailedJobsButton = String(localized: "code.write.confirm.restartFailedJobs.button", defaultValue: "Restart Failed Jobs",
                                                comment: "Code navigation: confirms restarting the failed jobs of a CI run (count unknown).")
    static let restartFailedStagesButton = String(localized: "code.write.confirm.restartFailedStages.button", defaultValue: "Restart Failed Stages",
                                                  comment: "Code navigation, Azure DevOps: confirms restarting the failed stages of a run (count unknown).")

    /// "The 2 failed jobs run again."
    static func failedJobsRunAgain(_ count: Int) -> String {
        String(localized: "code.write.confirm.failedJobs", defaultValue: "The \(count) failed jobs run again.",
               comment: "Code navigation: what restarting the failed jobs of a CI run does. The placeholder is how many jobs failed.")
    }

    /// "The 2 failed stages run again."
    static func failedStagesRunAgain(_ count: Int) -> String {
        String(localized: "code.write.confirm.failedStages", defaultValue: "The \(count) failed stages run again.",
               comment: "Code navigation, Azure DevOps: what restarting the failed stages of a run does. The placeholder is how many stages failed.")
    }

    /// "Then Deploy runs."
    static func thenStagesRun(_ stages: [String]) -> String {
        let names = stages.formatted(.list(type: .and).locale(.app))
        return String(localized: "code.write.confirm.thenStages", defaultValue: "Then \(names) runs.",
                      comment: "Code navigation: after the failed jobs run again, the stages that didn't run go on. The placeholder is one or more stage names, e.g. Deploy.")
    }

    static let passedJobsStay = String(localized: "code.write.confirm.passedJobsStay", defaultValue: "The jobs that passed stay as they are.",
                                       comment: "Code navigation: restarting the failed jobs leaves the passed ones alone.")
    static let passedStagesStay = String(localized: "code.write.confirm.passedStagesStay", defaultValue: "The stages that passed stay as they are.",
                                         comment: "Code navigation, Azure DevOps: restarting the failed stages leaves the passed ones alone.")

    /// The repository home's card (no job counts there).
    static func failedJobsOfRunAgain(_ run: String) -> String {
        String(localized: "code.write.confirm.failedJobsOf", defaultValue: "The failed jobs of \(run) run again. The jobs that passed stay as they are.",
               comment: "Code navigation: what restarting the failed jobs of a CI run does (from the repository's latest run). The placeholder is the run, e.g. UI Tests #811.")
    }

    static func failedStagesOfRunAgain(_ run: String) -> String {
        String(localized: "code.write.confirm.failedStagesOf", defaultValue: "The failed stages of \(run) run again. The stages that passed stay as they are.",
               comment: "Code navigation, Azure DevOps: what restarting the failed stages of a run does (from the repository's latest run). The placeholder is the run, e.g. UI Tests #811.")
    }

    /// "Restart 2 Jobs".
    static func restartJobsButton(_ count: Int) -> String {
        String(localized: "code.write.confirm.restartJobs", defaultValue: "Restart \(count) Jobs",
               comment: "Code navigation: confirms restarting the failed jobs of a CI run. The placeholder is how many.")
    }

    /// "Restart 2 Stages".
    static func restartStagesButton(_ count: Int) -> String {
        String(localized: "code.write.confirm.restartStages", defaultValue: "Restart \(count) Stages",
               comment: "Code navigation, Azure DevOps: confirms restarting the failed stages of a run. The placeholder is how many.")
    }

    /// GitHub: "Every job of UI Tests #811 runs again on master."
    static func everyJobRunsAgain(_ run: String, branch: String) -> String {
        String(localized: "code.write.confirm.everyJob", defaultValue: "Every job of \(run) runs again on \(branch).",
               comment: "Code navigation, GitHub: what restarting a whole CI run does. Arguments: the run (e.g. UI Tests #811), the branch.")
    }

    /// GitLab, Azure DevOps: a new run.
    static func newRunStarts(_ run: String, branch: String) -> String {
        String(localized: "code.write.confirm.newRun", defaultValue: "A new run of \(run) starts on \(branch), with every job.",
               comment: "Code navigation, GitLab and Azure DevOps: restarting a whole run starts a new one. Arguments: the run's pipeline (e.g. Build & Test), the branch.")
    }

    static func cancelMessage(_ run: String) -> String {
        String(localized: "code.write.confirm.cancel.message", defaultValue: "\(run) stops. The jobs that already finished keep their results.",
               comment: "Code navigation: what cancelling a CI run does. The placeholder is the run, e.g. Build & Test #812.")
    }

    // MARK: Toasts

    static func restartingFailed(_ run: String) -> String {
        String(localized: "code.write.toast.restartingFailed", defaultValue: "Restarting the failed jobs of \(run)",
               comment: "Code navigation: toast after the failed jobs of a CI run were restarted. The placeholder is the run, e.g. UI Tests #811.")
    }

    static func restarting(_ run: String) -> String {
        String(localized: "code.write.toast.restarting", defaultValue: "Restarting \(run)",
               comment: "Code navigation: toast after every job of a CI run was restarted. The placeholder is the run, e.g. UI Tests #811.")
    }

    static func queued(_ run: String) -> String {
        String(localized: "code.write.toast.queued", defaultValue: "\(run) queued",
               comment: "Code navigation: toast after a new CI run was started (run by hand, or restart all on GitLab / Azure DevOps). The placeholder is the run, e.g. Release TestFlight #78.")
    }

    static func cancelling(_ run: String) -> String {
        String(localized: "code.write.toast.cancelling", defaultValue: "Canceling \(run)",
               comment: "Code navigation: toast after a CI run was asked to stop. The placeholder is the run, e.g. Build & Test #812.")
    }

    /// "UI Tests #811" (the name alone without a number).
    static func runTitle(_ run: CodePipelineRun) -> String {
        let name = run.name ?? PipelineRunDetailCopy.untitled
        guard let number = run.runNumber, !number.isEmpty else { return name }
        return "\(name) #\(number)"
    }

    // MARK: Read-only sheet

    static let readOnlyTitle = String(localized: "code.write.readOnly.title", defaultValue: "This Token Only Reads",
                                      comment: "Code navigation: title of the sheet shown when a CI action needs write access the token lacks.")

    static func readOnlyMessage(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.write.readOnly.github", defaultValue: "To restart, cancel or run workflows, the token needs the Actions permission with read and write access (classic tokens: the repo scope). Branches, commits and diffs keep working without it.",
                          comment: "Code navigation, GitHub: why a CI action needs a new token. Actions and repo are GitHub's permission and scope names.")
        case .gitlab:
            return String(localized: "code.write.readOnly.gitlab", defaultValue: "To restart, cancel or run pipelines, the token needs the api scope and the Developer role in this project. Branches, commits and diffs keep working without it.",
                          comment: "Code navigation, GitLab: why a CI action needs a new token. api is GitLab's scope name; Developer is GitLab's role name.")
        case .azureDevOps:
            return String(localized: "code.write.readOnly.azure", defaultValue: "To restart, cancel or run pipelines, the token needs the Build scope with Read & execute. Branches, commits and diffs keep working without it.",
                          comment: "Code navigation, Azure DevOps: why a CI action needs a new token. Build and Read & execute are Azure DevOps' scope names.")
        }
    }

    /// The permission's own name, as the host writes it (not translated).
    static func writePermission(_ host: CodeHostKind) -> String {
        switch host {
        case .github:      return "Actions: Read and write"
        case .gitlab:      return "api"
        case .azureDevOps: return "Build: Read & execute"
        }
    }
}
