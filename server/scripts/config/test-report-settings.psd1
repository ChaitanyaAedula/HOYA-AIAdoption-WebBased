# Settings for test-report.ps1 (Test Report: progress by cycle, area and E2E process, from an Azure DevOps test plan).
# To reuse the report for another project, change only the values in this file. The purpose of each setting is on its right.
# Do not put tokens or credentials here; Azure DevOps sign-in and the organization/project stay in ado-config.ps1.
# Not settings: the test plan (picked in a window on every run), the metric column names, the report structure
# (cycles are the suites directly under the plan's root suite; the second suite level under a cycle is the
# "E2E process") and technical values such as the API version.
@{
	TimeZoneId            = 'Singapore Standard Time'   # Time zone that turns Azure DevOps (UTC) dates into calendar dates and decides "today" for the "to date" progress
	TargetDateFieldName   = 'Target Date'               # Exact (case-sensitive) display name of the test case's planned-date field; must match one field. Drives Planned, Planned To Date and progress %
	CycleSuitePrefix      = 'SIT-'                      # Removed from the start of a cycle suite's name to make its label ('SIT-Cycle 1' -> 'Cycle 1'); '' keeps the names as they are
	CycleSuiteNamePattern = ''                          # Optional regex on suite names: only matching suites directly under the plan's root suite count as cycles; '' = all of them
	DefaultCycleLabel     = 'Cycle 1'                   # Cycle selected by default in the E2E Progress View; must be a cycle label (suite name without the prefix) or 'All'
	UnassignedLabel       = 'Unassigned'                # Text shown when a test case has no area path, or no E2E process (second-level suite)
	UnnamedSuiteLabel     = 'Suite'                     # Name used for a cycle suite that has no name; the suite ID is added after it, e.g. 'Suite 1234'
	OutputFilePrefix      = 'TestReport'               # Start of the output file name; the run time and .xlsx are added, e.g. TestReport_20261117_153000.xlsx

	# How each test outcome from Azure DevOps is counted (texts are compared in lower case). An outcome counts as
	# "executed" if it is in any list below. The Excel formulas use the fixed words passed / failed / blocked / not applicable.
	Statuses = @{
		Passed        = @('passed')                                                       # Outcomes counted in the Passed column
		Failed        = @('failed')                                                       # Outcomes counted in the Failed column
		Blocked       = @('blocked')                                                      # Outcomes counted in the Blocked column
		NotApplicable = @('not applicable', 'notapplicable')                              # Outcomes counted in the Not Applicable column
		OtherExecuted = @('inconclusive', 'timeout', 'aborted', 'warning', 'error')       # Count as executed (they get an execution date) but have no column of their own
	}

	# Worksheet names the report creates; each must be different, at most 31 characters, and without \ / ? * : [ ]
	Sheets = @{
		OverallProgress = 'Overall Progress View'    # Day-by-day progress for the selected cycle
		AreaProgress    = 'Area-wise Progress View'  # Day-by-day progress split by area path
		E2EProgress     = 'E2E Progress View'        # Execution status counts per E2E process
		ProgressSource  = 'Progress Source'          # Hidden sheet with the raw rows the progress formulas read
	}

	# Heading text at the top of the progress sheets
	Titles = @{
		Overall = 'Cycle 1 - Overall Progress View'    # Heading of the Overall Progress View sheet
		Area    = 'Cycle 1 - Area-wise Progress View'  # Heading of the Area-wise Progress View sheet
	}
}
