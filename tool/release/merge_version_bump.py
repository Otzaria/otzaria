"""Merge an owner-requested version bump through the protected dev PR route.

The scoped GITHUB_TOKEN creates a branch and PR for this run; the merge API
applies the normal branch rules. No keys, bypass, approvals or auto-merge
setting are required. stdout is the single verified source SHA for the build.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import time
from urllib.parse import urlencode

REPOSITORY = "Otzaria/otzaria"


def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], text=True).strip()


def api(path: str, method: str = "GET", **body):
    command = ["gh", "api", "--method", method, f"repos/{REPOSITORY}/{path}"]
    if body:
        command += ["--input", "-"]
    result = subprocess.run(command, input=json.dumps(body) if body else None, text=True,
                            stdout=subprocess.PIPE, check=True)
    return json.loads(result.stdout)


def remote_head(branch: str) -> str:
    line = git("ls-remote", "--refs", "origin", f"refs/heads/{branch}")
    return line.split()[0] if line else ""


def pull_for(branch: str):
    query = urlencode({"base": "dev", "head": f"Otzaria:{branch}", "state": "all"})
    pulls = api("pulls?" + query)
    if len(pulls) > 1:
        raise ValueError("multiple version PRs for this run")
    return pulls[0] if pulls else None


def verify_pr(pr: dict, branch: str, head: str) -> None:
    if (pr["user"]["id"] != 41898282 or pr["head"]["repo"]["full_name"] != REPOSITORY
            or pr["head"]["ref"] != branch or pr["head"]["sha"] != head
            or pr["base"]["repo"]["full_name"] != REPOSITORY or pr["base"]["ref"] != "dev"):
        raise ValueError("the version PR identity, branch or head changed")


def remove_own_branch(branch: str, head: str) -> None:
    # GitHub normally deletes this automatically. A lease protects any newer ref.
    if remote_head(branch) == head:
        ref = f"refs/heads/{branch}"
        try:
            git("push", f"--force-with-lease={ref}:{head}", "origin", f":{ref}")
        except subprocess.CalledProcessError:
            # The repository's auto-delete-on-merge may have won the same race.
            if remote_head(branch):
                raise


def publish(trigger: str, run_id: str) -> str:
    if not re.fullmatch(r"[0-9a-f]{40}", trigger) or not re.fullmatch(r"[1-9][0-9]*", run_id):
        raise ValueError("invalid triggering commit or Actions run ID")
    head = git("rev-parse", "HEAD")
    if git("show", "-s", "--format=%P", head) != trigger:
        raise ValueError("the version commit must be the direct child of the triggering revision")
    branch = f"release-version/run-{run_id}"
    pr = pull_for(branch)
    if pr:
        verify_pr(pr, branch, head)
    if not pr or not pr["merged_at"]:
        if remote_head("dev") != trigger:
            raise ValueError("dev moved since this run started; start a release from the current dev")
        if not pr:
            existing = remote_head(branch)
            if existing and existing != head:
                raise ValueError("a different commit already occupies this run's version branch")
            if not existing:
                ref = f"refs/heads/{branch}"
                git("push", f"--force-with-lease={ref}:", "origin", f"{head}:{ref}")
            try:
                pr = api("pulls", "POST", base="dev", head=branch,
                         title=f"Release version {git('show', '-s', '--format=%s', head)}",
                         body=f"Generated release metadata for Actions run {run_id} at {trigger}.")
            except subprocess.CalledProcessError:
                # The create request may have succeeded before the response was lost.
                pr = pull_for(branch)
                if not pr:
                    remove_own_branch(branch, head)
                    raise
            verify_pr(pr, branch, head)
        path = f"pulls/{pr['number']}"
        for _ in range(15):
            pr = api(path)
            verify_pr(pr, branch, head)
            if pr["merged_at"]:
                break
            if pr["state"] != "open" or pr["base"]["sha"] != trigger:
                raise ValueError("the version PR was closed or its target revision changed")
            if pr["mergeable"] is None:
                time.sleep(2)
                continue
            if not pr["mergeable"] or remote_head("dev") != trigger:
                raise ValueError("the version PR cannot merge at the triggering revision")
            result = api(path + "/merge", "PUT", sha=head, merge_method="squash",
                         commit_title=git("show", "-s", "--format=%s", head), commit_message="")
            if not result.get("merged"):
                raise ValueError("GitHub did not merge the version PR under its normal branch rules")
            # A successful PUT can precede the updated PR record. Re-read it
            # before accepting the result; a retry recognizes the merged PR.
            for _ in range(5):
                pr = api(path)
                verify_pr(pr, branch, head)
                if pr["merged_at"]:
                    break
                time.sleep(1)
            break
    if not pr["merged_at"] or not pr["merge_commit_sha"]:
        raise ValueError("the version PR is not merged; retry after GitHub has evaluated its branch rules")
    merged = pr["merge_commit_sha"]
    git("fetch", "--no-tags", "--depth=2", "origin", merged)
    # The merge API locks the PR head, not the base. Check both the parent and
    # the full tree and refuse a release if another writer won the final race.
    if (git("show", "-s", "--format=%P", merged) != trigger
            or git("rev-parse", f"{merged}^{{tree}}") != git("rev-parse", f"{head}^{{tree}}")
            or remote_head("dev") != merged):
        raise ValueError("dev moved during the version merge; its source cannot be released by this run")
    remove_own_branch(branch, head)
    return merged


if __name__ == "__main__":
    try:
        if os.environ.get("GITHUB_REPOSITORY") != REPOSITORY or os.environ.get("GITHUB_REF") != "refs/heads/dev":
            raise ValueError("the protected version PR route requires the official dev branch")
        print(publish(os.environ["GITHUB_SHA"], os.environ["GITHUB_RUN_ID"]))
    except (KeyError, RuntimeError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Version bump failed: {error}")
