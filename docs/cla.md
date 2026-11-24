# Recording CLA signatures

This page is for the maintainer. Contributors sign the
[CLA](../CLA.md) by writing a sentence in their pull request (see
[CONTRIBUTING](../CONTRIBUTING.md)). The maintainer then records the signature.

## How the check works

- The workflow `.github/workflows/cla.yml` runs on every pull request. It takes
  the PR author and the author of every commit of the pull request and calls
  `tool/check_cla.py` with `signatures/cla.json`.
- A login passes if it is a maintainer or a bot in that file, or if it has a
  signature for an accepted version of the CLA. Logins are not case sensitive.
- The check is red for everyone else. It also fails if the file is broken, so
  that an error never lets anyone through.
- The script and the file come from the **base branch**, not from the pull
  request. The workflow uses `pull_request_target` for this reason, so a pull
  request cannot change the check or add its own name. This is only safe
  because the workflow does not check out or run code of the pull request.
  Do not change that (no checkout of the pull request, no build or test steps,
  no secrets, no more rights for the token).
- A commit whose author has no GitHub account behind its e-mail address has no
  login. The check cannot see such an author. The PR author must sign anyway.
  Ask for a signature in the pull request when a commit comes from someone else.

## Recording a signature

1. Open the pull request and find the comment with the sentence
   `I have read the CLA Document and I hereby sign the CLA`. The comment must be
   written by the author of the pull request (or by the author of the commit
   who signs), and the sentence must be there word for word.
2. Note the link to the comment (the date is on the comment). Comments can be
   edited or deleted later, so record the signature at once.
3. Look up the numeric GitHub ID of the person:

   ```bash
   curl -s https://api.github.com/users/<login> | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])"
   ```

4. Add an entry to `signatures` in `signatures/cla.json` on the main branch and
   commit it on its own, for example `Recorded CLA signature of <login>`:

   ```json
   {
     "login": "<login>",
     "id": 12345,
     "date": "2026-12-01",
     "cla_version": "1.0",
     "pull_request": "https://github.com/Powerbambus/inkflux/pull/7",
     "comment": "https://github.com/Powerbambus/inkflux/pull/7#issuecomment-123456789"
   }
   ```

   `cla_version` is the "Version" at the top of `CLA.md` that was valid when
   the person signed.
5. Run the check again on the pull request (Actions, "Re-run all jobs"), or ask
   for a new push. The workflow reads the file from the base branch each time it
   runs.

You can test the file on your machine:

```bash
python3 tool/check_cla.py signatures/cla.json <login> [<login> ...]
python3 -m unittest discover -s tool -p 'test_*.py'
```

## Changing the CLA

- A change that is only wording and does not make the agreement worse for
  contributors: raise the version in `CLA.md` (for example `1.1`) and add it to
  `accepted_versions`. Old signatures keep counting.
- A change that needs new consent (section 7 of the CLA): raise the version and
  put **only** the new version in `accepted_versions`. Everyone then has to sign
  again; old entries stay in the file as a record.

## One-time setup on GitHub

- Settings, Rules (or Branches): require the status check `cla` for the main
  branch, so that a pull request cannot be merged while it is red.
- Settings, Actions: keep "Require approval for first-time contributors" on.
  Workflows of new contributors then wait for you.
- Review every pull request that touches `.github/workflows/`, `tool/` or
  `signatures/` with extra care, also if the check is green.

## Data

An entry holds the GitHub login, the numeric ID, the date and the links to the
pull request and the comment. The file is public with the repository. See
section 8 of the CLA for the legal basis. To delete a person's entry on request,
remove it from the file; the history of the repository still holds it, so say
that in your answer.
