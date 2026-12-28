import Foundation

@MainActor
enum AppComposition {
  static func makeLiveRuntime() -> AppRuntimeController {
    let paths = StoragePaths.default()
    let settingsStore = HostSettingsStore(paths: paths)
    let dependencies = AppRuntimeController.Dependencies(
      paths: paths,
      environment: SystemApplicationEnvironment(),
      localization: LocalizationController(),
      reduceMotion: ReduceMotionObserver(),
      settingsStore: settingsStore,
      launchMode: LaunchModeDetector.detect(),
      makeCore: {
        let protector = KeychainSecretProtector.makeDefault()
        try? protector.prewarm()
        do {
          let client = try LiveReceiverCoreClient(
            storageDirectory: paths.applicationSupportDirectory,
            secretProtector: protector
          )
          return CoreRuntime(
            client: client,
            connectivity: client.connectivity,
            sessionState: client.sessionState,
            teardown: { protector.teardown() }
          )
        } catch {
          protector.teardown()
          throw error
        }
      }
    )
    return AppRuntimeController(dependencies: dependencies)
  }
}
