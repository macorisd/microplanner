import subprocess
import sys
import unittest
from unittest.mock import Mock

import build_android_ci as ci


class AndroidBuildRetryTests(unittest.TestCase):
    def test_rate_limit_recovers_with_exponential_backoff(self):
        run = Mock(side_effect=[
            (1, "Could not GET 'https://repo.maven.apache.org/maven2/kotlin.pom'. "
                'Received status code 429 from server: Too Many Requests'),
            (1, 'Received status code 503 from server: Service Unavailable'),
            (0, 'Built app-release.apk'),
        ])
        sleep = Mock()
        self.assertEqual(ci.build('release', execute=run, sleep=sleep), 0)
        self.assertEqual([call.args[0] for call in sleep.call_args_list], [30, 60])
        self.assertTrue(all(call.args[0] == ['flutter', 'build', 'apk', '--release']
                            for call in run.call_args_list))

    def test_persistent_rate_limit_fails_after_four_attempts(self):
        run = Mock(return_value=(17, 'Received status code 429 from server'))
        sleep = Mock()
        self.assertEqual(ci.build('debug', execute=run, sleep=sleep), 17)
        self.assertEqual(run.call_count, 4)
        self.assertEqual([call.args[0] for call in sleep.call_args_list], [30, 60, 120])

    def test_real_build_failures_and_unknown_network_warnings_are_not_retried(self):
        for output in ['Compilation failed: unresolved reference', 'Missing signing key',
                       'Received status code 404 from server',
                       '[!] Gradle threw an error while downloading artifacts from the network.']:
            with self.subTest(output=output):
                run = Mock(return_value=(1, output))
                sleep = Mock()
                self.assertEqual(ci.build('debug', execute=run, sleep=sleep), 1)
                run.assert_called_once()
                sleep.assert_not_called()

    def test_success_and_compiler_failure_after_network_recovery(self):
        run = Mock(return_value=(0, 'Built'))
        sleep = Mock()
        self.assertEqual(ci.build('debug', execute=run, sleep=sleep), 0)
        sleep.assert_not_called()
        run = Mock(side_effect=[(1, 'Received status code 502'), (9, 'Compilation failed')])
        self.assertEqual(ci.build('debug', execute=run, sleep=sleep), 9)
        self.assertEqual(run.call_count, 2)

    def test_streaming_runner_preserves_output_and_exit_code(self):
        code, log = ci.run_flutter([sys.executable, '-c',
            "import sys; print('download failure', flush=True); sys.exit(7)"])
        self.assertEqual(code, 7)
        self.assertIn('download failure', log)

    def test_invalid_cli_mode_fails_without_building(self):
        result = subprocess.run([sys.executable, ci.__file__, 'other'], capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b'Usage:', result.stderr)


if __name__ == '__main__':
    unittest.main()
