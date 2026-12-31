import SolonCore

extension CapabilityRegistry {
    /// Every capability built into Solon: `app.open`, `url.open` and `window.move`.
    public static func builtIn(
        windows: any WindowMoving, catalog: ApplicationCatalog = ApplicationCatalog()
    ) -> CapabilityRegistry {
        CapabilityRegistry([
            OpenApplicationCapability(catalog: catalog),
            OpenURLCapability(),
            MoveWindowCapability(windows: windows, catalog: catalog),
        ])
    }
}
