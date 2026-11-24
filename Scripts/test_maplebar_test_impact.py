import unittest
from types import SimpleNamespace

from maplebar_test_impact import impact_arguments, partition_selections, plan_tests


def target(name, kind="regular", path=None, dependencies=(), exclude=()):
    return {"name": name, "type": kind, "path": path,
            "dependencies": [{"target": [dep, None]} for dep in dependencies],
            "exclude": list(exclude)}


class TestImpactTests(unittest.TestCase):
    def setUp(self):
        self.package = {"targets": [
            target("Core"),
            target("App", dependencies=("Core",)),
            target("Plugin", dependencies=("Core",)),
            target("Replay"),
            target("AppTests", "test", "Tests", ("App",), ("ReplayTests",)),
            target("PluginTests", "test", "TestsPlugin", ("Plugin",)),
            target("ReplayTests", "test", "Tests/ReplayTests", ("Replay",)),
        ]}

    def test_app_changes_select_app_tests_not_unrelated_targets(self):
        result = plan_tests(self.package, ["Sources/App/Menu.swift", "version.env"])
        self.assertEqual(result["mode"], "advisory")
        self.assertEqual(result["testTargets"], ["AppTests"])
        self.assertEqual(result["filter"], r"^(AppTests)\.")

    def test_transitive_dependents_are_included(self):
        self.assertEqual(plan_tests(self.package, ["Sources/Core/Model.swift"])["testTargets"],
                         ["AppTests", "PluginTests"])

    def test_nested_test_root_beats_broad_parent(self):
        self.assertEqual(plan_tests(self.package, ["Tests/ReplayTests/Case.swift"])["testTargets"],
                         ["ReplayTests"])

    def test_both_sides_of_a_move_are_considered(self):
        self.assertEqual(plan_tests(self.package, ["Sources/App/Old.swift", "Sources/Replay/New.swift"])["testTargets"],
                         ["AppTests", "ReplayTests"])

    def test_shared_and_unknown_changes_require_full_tests(self):
        for paths in ([], ["version.env"], ["Package.swift"], ["Package.resolved"],
                      ["Scripts/test.sh"], ["WidgetExtension/project.yml"],
                      ["Sources/Application/Unmapped.swift"],
                      ["Sources/App/Menu.swift", "Unknown.txt"]):
            result = plan_tests(self.package, paths)
            self.assertEqual(result["mode"], "full")
            self.assertEqual(result["testTargets"], ["AppTests", "PluginTests", "ReplayTests"])

    def test_unknown_dependency_is_conservative(self):
        self.package["targets"][1]["dependencies"] = [{"byName": ["Unknown", None]}]
        self.assertEqual(plan_tests(self.package, ["Sources/App/Menu.swift"])["mode"], "full")


class TestSelectionTests(unittest.TestCase):
    def setUp(self):
        self.selections = [SimpleNamespace(name=name) for name in
                           ["AppTests.Example", "AppTests.top()", "AppTestsExtra.Example", "OtherTests.Suite"]]

    def test_exact_module_selection_not_prefix_match(self):
        affected, remaining = partition_selections(self.selections, ["AppTests"])
        self.assertEqual(affected, self.selections[:2])
        self.assertEqual(remaining, self.selections[2:])

    def test_missing_or_invalid_module_falls_back_to_full(self):
        for targets in ([], ["AppTests", "AbsentTests"], ["App.*"], [""]):
            self.assertEqual(partition_selections(self.selections, targets), ([], self.selections))

    def test_unknown_discovery_identity_forces_full(self):
        selections = self.selections + [SimpleNamespace(name="Unknown")]
        self.assertEqual(partition_selections(selections, ["AppTests"]), ([], selections))

    def test_only_valid_advisory_plan_constructs_arguments(self):
        plan = {"mode": "advisory", "testTargets": ["OtherTests", "AppTests", "AppTests"]}
        self.assertEqual(impact_arguments(plan, "focused"),
                         ["--impact-mode", "focused", "--impact-target", "AppTests",
                          "--impact-target", "OtherTests"])
        for invalid in (None, {"mode": "full"}, {"mode": "advisory", "testTargets": ["--limit-groups"]}):
            self.assertEqual(impact_arguments(invalid, "focused"), [])


if __name__ == "__main__":
    unittest.main()
