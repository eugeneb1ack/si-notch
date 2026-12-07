#!/usr/bin/env python3
"""Retry attempt one only for a GitHub-hosted test job that never acquired a runner."""

import json
import os
import re
import subprocess
from pathlib import Path


WORKFLOW_PATH = '.github/workflows/ci.yml'
CAPACITY_ERROR = 'The job was not acquired by Runner of type hosted even after multiple attempts'
CAPACITY_NOTICE = 'Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.'


def is_id(value):
    return type(value) is int and value > 0


def run_matches(run, repo_id):
    return (is_id(run.get('id'))
            and run.get('path') == WORKFLOW_PATH
            and run.get('status') == 'completed'
            and run.get('conclusion') == 'failure'
            and is_id(run.get('workflow_id'))
            and isinstance(run.get('head_sha'), str)
            and re.fullmatch(r'[0-9a-f]{40}', run['head_sha'])
            and type(run.get('run_attempt')) is int and run['run_attempt'] == 1
            and (run.get('repository') or {}).get('id') == repo_id
            and (run.get('head_repository') or {}).get('id') == repo_id
            and run.get('event') in ('push', 'pull_request', 'workflow_dispatch'))


def api(endpoint, *, method='GET'):
    result = subprocess.run(
        ['gh', 'api', '--hostname', 'github.com', '--method', method, endpoint],
        check=True, capture_output=True, text=True, timeout=20)
    return json.loads(result.stdout) if method == 'GET' else None


def recover(event, repo):
    if not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', repo):
        raise ValueError('Invalid repository name')
    repo_id = event['repository']['id']
    trigger = event['workflow_run']
    if not is_id(repo_id) or event['repository']['full_name'] != repo or not run_matches(trigger, repo_id):
        return False

    repo_path = f'repos/{repo}'
    run_path = f"{repo_path}/actions/runs/{trigger['id']}"

    def unchanged_run():
        run = api(run_path)
        return (run_matches(run, repo_id)
                and all(run.get(field) == trigger.get(field)
                        for field in ('id', 'workflow_id', 'event', 'head_sha', 'conclusion')))

    if not unchanged_run():
        return False

    jobs = api(f'{run_path}/attempts/1/jobs?per_page=100')
    # Do not trigger a broad failed-jobs rerun if CI ever gains more jobs.
    if jobs.get('total_count') != 1 or len(jobs['jobs']) != 1:
        return False
    job, = jobs['jobs']
    if (job.get('name') != 'test' or job.get('labels') != ['macos-15']
            or job.get('run_id') != trigger['id'] or job.get('run_attempt') != 1
            or job.get('status') != 'completed' or job.get('conclusion') != 'cancelled'
            or job.get('steps') != [] or job.get('runner_id') not in (None, 0)
            or job.get('runner_name') not in (None, '')):
        return False

    check_url = job.get('check_run_url') or ''
    check = re.fullmatch(rf'https://api\.github\.com/{re.escape(repo_path)}/check-runs/([1-9][0-9]*)',
                         check_url)
    if not check:
        return False
    annotations = api(f'{repo_path}/check-runs/{check[1]}/annotations?per_page=100')
    if not isinstance(annotations, list) or not all(isinstance(item, dict) for item in annotations):
        return False
    signatures = [(item.get('path'), item.get('annotation_level'), item.get('message'))
                  for item in annotations]
    error = ('.github', 'failure', CAPACITY_ERROR)
    notice = ('.github', 'notice', CAPACITY_NOTICE)
    if signatures.count(error) != 1 or signatures.count(notice) > 1:
        return False
    if any(item not in (error, notice) for item in signatures):
        return False

    # Serialize duplicate watchdog deliveries by source run, then check the live attempt again.
    if not unchanged_run():
        return False
    api(f'{run_path}/rerun-failed-jobs', method='POST')
    print(f"Queued a one-time macOS runner assignment retry for run {trigger['id']}.")
    return True


if __name__ == '__main__':
    payload = json.loads(Path(os.environ['GITHUB_EVENT_PATH']).read_text())
    if not recover(payload, os.environ['GITHUB_REPOSITORY']):
        print('No eligible macOS runner assignment failure.')
