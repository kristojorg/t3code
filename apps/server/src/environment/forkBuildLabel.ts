// scripts/t4.sh adds two digits to the run number of the nightly it builds on; upstream has four.
const FORK_BUILD = /-nightly\.\d{8}\.(\d{4,})\d{2}$/;
const MARK = / · t4 \d+$/;

/** Rename dialogs start from the label and save it back, so a mark in `name` is replaced. */
export const forkBuildLabel = (name: string, version: string) => {
  const nightly = FORK_BUILD.exec(version)?.[1];
  const plain = name.replace(MARK, "");
  return nightly === undefined ? plain : `${plain} · t4 ${nightly}`;
};
