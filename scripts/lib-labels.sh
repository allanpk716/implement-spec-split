#!/usr/bin/env bash
# The triage labels that hold a Ticket for a person (票 #86; GLOSSARY.md
# "Pending ticket"): a reporter's information, a maintainer's triage, or the
# decision not to fix it. release.sh's gate and the graph's `on_hold` flag both
# read this one list, so it is defined here and nowhere else (票 #124). Not in
# lib-graph.sh: pipeline-status.sh, the graph's producer, must not source the
# graph reader. Plain bash, no tool options — Git Bash runs it (ADR 0005).
HOLD_LABELS=(needs-info needs-triage wontfix)
