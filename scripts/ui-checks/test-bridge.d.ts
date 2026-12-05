// Test-only bridge injected by `SelfTest.installTestBridge` during `--script`
// runs. Kept out of `lister.d.ts` so user scripts never see it.
declare namespace ListerTestBridge {
  type PaneSide = "left" | "right" | "active";

  interface NavLockState {
    readonly enabled: boolean;
    readonly desynced: boolean;
  }

  interface PaneState {
    readonly checkboxMode: boolean;
    readonly checkedCount: number;
    readonly hiddenSelectionCount: number;
    readonly flatView: string;
    readonly viewMode: string;
  }

  interface MenuKeyBinding {
    readonly key: string;
    readonly modifiers: readonly string[];
  }

  interface DetailsMetrics {
    readonly rowHeight: number;
    readonly fontSize: number;
  }

  interface FileInfo {
    readonly isAlias: boolean;
    readonly symlinkTarget: string | null;
    readonly realPath: string;
  }

  interface CheckboxCellState {
    readonly visible: boolean;
    readonly checked: boolean;
  }

  interface CheckboxProbeResult {
    readonly checked: boolean;
    readonly fired: boolean;
  }

  interface TestBridge {
    waitIdle(maxSeconds?: number): void;
    tempDir(prefix?: string): string;
    removeDir(path: string): boolean;
    click(label: string): string;
    navLock(): NavLockState;
    paneState(side?: PaneSide): PaneState;
    checkboxCell(row: number, side?: PaneSide): CheckboxCellState;
    selectRows(rows: number[], side?: PaneSide): void;
    action(name: string, side?: PaneSide): boolean;
    setFlatView(mode: string, side?: PaneSide): boolean;
    saveFilter(name: string): void;
    removeSavedFilter(name: string): void;
    selectExpression(expression: string): void;
    getPref(key: string): unknown;
    setPref(key: string, value: unknown): boolean;
    menuKey(selectorName: string): MenuKeyBinding | null;
    detailsMetrics(itemName?: string): DetailsMetrics;
    fileInfo(path: string): FileInfo;
    probeCheckboxButton(): CheckboxProbeResult;
  }
}

declare const __test: ListerTestBridge.TestBridge;
