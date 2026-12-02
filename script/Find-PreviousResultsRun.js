// Finds the most recent earlier run of this workflow that uploaded Maester test results, so the action can
// download them and Maester 3 can show "Changes since last run" in the report.
//
// Invoked from action.yml via actions/github-script (the action path is passed through the MAESTER_ACTION_PATH
// env var to stay Windows-safe):
//   const path = require('path');
//   const find = require(path.join(process.env.MAESTER_ACTION_PATH, 'script', 'Find-PreviousResultsRun.js'));
//   await find({ github, context, core });
//
// Sets the outputs run-id (the earlier run) and artifact-ids (its maester-test-results-* artifacts, comma
// separated). Sets neither when there is no earlier result. Never fails the step: reading the workflow's runs
// needs the 'actions: read' permission, and without it the action runs as before, with a notice.

const ARTIFACT_PREFIX = 'maester-test-results-';
// How many earlier runs to look through for one that still has results (a run may have failed before the
// upload, or its artifacts may have expired).
const MAX_RUNS = 20;

async function findPreviousResultsRun({ github, context, core }) {
  const { owner, repo } = context.repo;
  const currentRunId = context.runId;

  try {
    const { data: currentRun } = await github.rest.actions.getWorkflowRun({ owner, repo, run_id: currentRunId });
    const currentCreated = new Date(currentRun.created_at);

    const { data: runs } = await github.rest.actions.listWorkflowRuns({
      owner,
      repo,
      workflow_id: currentRun.workflow_id,
      status: 'completed',
      per_page: MAX_RUNS,
    });

    // Newest first, as the API returns them; only runs started before this one.
    const earlier = runs.workflow_runs.filter(
      (run) => run.id !== currentRunId && new Date(run.created_at) < currentCreated
    );

    for (const run of earlier) {
      const allArtifacts = await github.paginate(github.rest.actions.listWorkflowRunArtifacts, {
        owner,
        repo,
        run_id: run.id,
        per_page: 100,
      });
      const artifacts = allArtifacts.filter((a) => a.name.startsWith(ARTIFACT_PREFIX) && !a.expired);
      if (artifacts.length > 0) {
        core.info(`📈 Comparing with the results of run ${run.id}.`);
        core.setOutput('run-id', String(run.id));
        core.setOutput('artifact-ids', artifacts.map((a) => a.id).join(','));
        return { runId: run.id, artifactIds: artifacts.map((a) => a.id) };
      }
    }

    core.info('📈 No earlier Maester results found for this workflow. The next run will show changes since this one.');
  } catch (error) {
    if (error && (error.status === 403 || error.status === 404)) {
      core.notice(
        "Can't read this workflow's earlier runs, so the report won't show changes since the last run. " +
          "Add 'actions: read' to the job's permissions, or set include_previous_results: false to hide this notice."
      );
    } else {
      core.warning(`Couldn't look up the previous Maester results: ${error && error.message ? error.message : error}`);
    }
  }
  return null;
}

module.exports = findPreviousResultsRun;
module.exports.ARTIFACT_PREFIX = ARTIFACT_PREFIX;
