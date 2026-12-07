"""The privileged watchdog must never retry failures that ran user code."""

import copy
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location(
    'watchdog', Path(__file__).resolve().parents[2] / 'scripts/retry-hosted-ci.py')
watchdog = importlib.util.module_from_spec(spec)
spec.loader.exec_module(watchdog)

REPO = 'owner/repo'
RUN = f'repos/{REPO}/actions/runs/120'
JOBS = f'{RUN}/attempts/1/jobs?per_page=100'
CHECK = f'repos/{REPO}/check-runs/121/annotations?per_page=100'
RERUN = f'{RUN}/rerun-failed-jobs'


class CapacityWatchdogTests(unittest.TestCase):
    def setUp(self):
        repo = {'id': 42, 'full_name': REPO}
        self.run_info = {
            'id': 120, 'workflow_id': 33, 'path': '.github/workflows/ci.yml',
            'event': 'workflow_dispatch', 'status': 'completed', 'conclusion': 'failure',
            'run_attempt': 1, 'repository': repo, 'head_repository': repo,
            'head_sha': 'a' * 40,
        }
        self.event = {'repository': copy.deepcopy(repo), 'workflow_run': copy.deepcopy(self.run_info)}
        self.job = {
            'id': 121, 'name': 'test', 'labels': ['macos-15'], 'run_id': 120,
            'run_attempt': 1, 'status': 'completed', 'conclusion': 'cancelled',
            'steps': [], 'runner_id': 0, 'runner_name': '',
            'check_run_url': f'https://api.github.com/repos/{REPO}/check-runs/121',
        }
        self.jobs = {'total_count': 1, 'jobs': [self.job]}
        self.annotations = [
            {
                'path': '.github',
                'annotation_level': 'failure',
                'message': 'The job was not acquired by Runner of type hosted even after multiple attempts',
            },
            {
                'path': '.github',
                'annotation_level': 'notice',
                'message': 'Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.',
            },
        ]
        self.posted = []
        self.run_queries = 0
        self.second_run = None

    def api(self, endpoint, *, method='GET'):
        if method == 'POST':
            self.posted.append(endpoint)
            self.assertEqual(endpoint, RERUN)
            return None
        self.assertEqual(method, 'GET')
        if endpoint == RUN:
            self.run_queries += 1
            if self.run_queries > 1 and self.second_run:
                return self.second_run
            return self.run_info
        return {JOBS: self.jobs, CHECK: self.annotations}[endpoint]

    def recover(self):
        with patch.object(watchdog, 'api', side_effect=self.api):
            return watchdog.recover(self.event, REPO)

    def test_hosted_macos_capacity_payload_retries_same_run_once(self):
        self.assertTrue(self.recover())
        self.assertEqual(self.posted, [RERUN])
        self.assertEqual(self.run_queries, 2)

    def test_real_test_failure_and_job_that_started_are_not_retried(self):
        pristine = self.job.copy()
        for fields in ({'conclusion': 'failure', 'steps': [{'name': 'Run tests'}]},
                       {'steps': [{'name': 'Set up job'}]},
                       {'runner_id': 999}, {'runner_name': 'GitHub Actions 10'}):
            with self.subTest(fields=fields):
                self.job.update(pristine | fields)
                self.assertFalse(self.recover())
        self.assertEqual(self.posted, [])

    def test_other_errors_missing_exact_annotation_and_mixed_failures(self):
        exact, notice = self.annotations
        for annotations in ([], [notice], [exact | {'message': 'The operation was canceled.'}],
                            [exact | {'annotation_level': 'warning'}],
                            [exact | {'path': 'README.md'}],
                            [exact, exact | {'message': 'Billing quota exceeded'}]):
            with self.subTest(annotations=annotations):
                self.annotations = annotations
                self.assertFalse(self.recover())
        self.assertEqual(self.posted, [])

    def test_fork_other_workflow_attempt_two_and_cancellation_do_not_query_api(self):
        for changes in ({'head_repository': {'id': 100}}, {'path': '.github/workflows/other.yml'},
                        {'run_attempt': 2}, {'conclusion': 'cancelled'},
                        {'event': 'pull_request_target'}):
            with self.subTest(changes=changes):
                self.event['workflow_run'] = self.run_info | changes
                self.assertFalse(self.recover())
        self.assertEqual(self.run_queries, 0)

    def test_manual_recovery_or_different_revision_wins_before_retry(self):
        for changes in ({'run_attempt': 2}, {'status': 'queued'}, {'head_sha': 'b' * 40}):
            with self.subTest(changes=changes):
                self.run_queries = 0
                self.second_run = self.run_info | changes
                self.assertFalse(self.recover())
        self.assertEqual(self.posted, [])

    def test_extra_jobs_wrong_runner_and_other_check_run_host_do_not_retry(self):
        pristine = self.job.copy()
        for fields in ({'labels': ['ubuntu-latest']},
                       {'run_id': 999},
                       {'check_run_url': 'https://external.example/check-runs/121'}):
            with self.subTest(fields=fields):
                self.job.update(pristine | fields)
                self.assertFalse(self.recover())
        self.jobs['total_count'] = 2
        self.job.update(pristine)
        self.assertFalse(self.recover())
        self.assertEqual(self.posted, [])

    def test_api_error_does_not_issue_write(self):
        with patch.object(watchdog, 'api', side_effect=RuntimeError('HTTP 503')) as api:
            with self.assertRaises(RuntimeError):
                watchdog.recover(self.event, REPO)
        api.assert_called_once_with(RUN)
