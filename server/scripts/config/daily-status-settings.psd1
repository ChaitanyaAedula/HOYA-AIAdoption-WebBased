# Settings for daily-status.ps1 (Daily Status page: TDS Tracker, Build Tracker, Status and Mini Status sheets).
# To reuse the report for another project, change only the values in this file. The purpose of each setting is on its right.
# Precedence: command-line parameter (-AsOfDate) > this file.
# Do not put tokens or credentials here; Azure DevOps sign-in and the organization/project stay in ado-config.ps1.
# Not settings: the sheet layout, the column labels, the formulas and the status labels (Delayed / On Track /
# Needs data), because the Daily Status page reads them by exact name.
@{
	TimeZoneId     = 'Singapore Standard Time'    # Time zone that decides what "today" is when -AsOfDate is not passed; "today" drives the percent-complete, expected-work and delay calculations
	NonWorkingDays = @('Saturday', 'Sunday')      # Days that do not count as working days when counting weekdays (expected work and delay in days); the other days count; no holiday list is used
	FdsKeyMarker   = 'FDS_'                       # Text in a PBI title that marks the FDS name; the text after it is the key used to find that FDS's tasks (a title without it gets a "no lookup key" warning)

	# The three saved Azure DevOps queries the report reads. Id is the query GUID (Boards > Queries > the query >
	# "Copy query ID"); Name is only used in log messages and the refresh summary. The keys tds, build and design are fixed.
	Queries = @{
		tds    = @{ Id = '598502d3-eceb-4de3-ac9c-c2138c99bed1'; Name = 'Design(TDD) PBIs - Status Reporting' }     # PBIs and tasks of the TDS (technical design) stage -> TDS Tracker sheet
		build  = @{ Id = '145d831a-57a6-4ccb-a631-2a22ee62603d'; Name = 'Design(Build) PBIs - Status Reporting' }   # PBIs and tasks of the Build stage -> Build Tracker sheet
		design = @{ Id = 'f7643581-596d-405b-9662-2601a8c91a68'; Name = 'Build PBIs(Excl Integrations)' }           # One row per FDS (design PBI) -> the rows of the Status and Mini Status sheets
	}

	# Tasks found for each FDS by title: the task title must contain Prefix and end with the FDS key (case-insensitive,
	# first match wins). Source says which query holds the task. The eight keys are fixed; Source and Prefix change per project.
	Tasks = @{
		handover   = @{ Source = 'tds';   Prefix = '310_Handover to Development' }          # Task for handing the FDS over to the dev team -> Status columns G-K (state, planned and actual dates) and the "FDS Handover Delay?" group
		design     = @{ Source = 'tds';   Prefix = 'Design' }                                # Design task that holds the TDS status -> Status column N
		document   = @{ Source = 'tds';   Prefix = '320_Document TDS' }                      # Task for writing the TDS -> TDS planned start (O) and actual start (Q)
		review     = @{ Source = 'tds';   Prefix = '330_AVA Peer Review' }                   # Task for the TDS peer review -> TDS planned finish (P), actual finish (R) and the TDS delay
		build      = @{ Source = 'build'; Prefix = 'Build' }                                 # Build task that holds the build status -> Status column U
		code       = @{ Source = 'build'; Prefix = '410_Develop Code' }                      # Task for developing the code -> Build planned start (V) and actual start (X)
		codeReview = @{ Source = 'build'; Prefix = '430_Conduct Code Review' }               # Task for the code review -> Build planned finish (W), actual finish (Y) and the Build delay
		functional = @{ Source = 'build'; Prefix = '440_Execute Handover to Functional' }    # Task for handing over to the functional team for FUT -> Status columns AB-AF and its delay
	}

	# Names of the project's custom Azure DevOps fields the report reads. Each must match exactly one field in the
	# project (by display name or reference name). They also appear as column labels.
	Fields = @{
		DevContributor1    = 'DevContributor1_ADF'       # First developer on a PBI/task -> TDS and Build trackers
		DevContributor2    = 'DevContributor2_ADF'       # Second developer on a PBI/task -> TDS and Build trackers
		DevContributor3    = 'DevContributor3_ADF'       # Third developer on a PBI/task -> Build tracker
		TdsStatus          = 'TDSStatus_ADF'             # Status of the TDS (technical design) work -> TDS Tracker and Status column N
		BuildStatus        = 'BuildStatus_ADF'           # Status of the build work -> Build Tracker and Status column U
		SessionStart       = 'SessionStart_ADF'          # Actual start date of a task -> the "Actual start" columns
		SessionEnd         = 'SessionEnd_ADF'            # Actual finish date of a task -> the "Actual finish" columns
		OriginalEstimate   = 'OriginalEstimateRevised_ADF'   # Revised original estimate in hours -> the divisor for "% Actual work Completed"
		DelayFrom          = 'DelayFrom_ADF'             # Where a delay originated -> shown in the trackers
		DelayReason        = 'DelayReason_ADF'           # Reason recorded for a delay -> copied into the Status sheet's delay-reason columns when a stage is delayed
		BlockedReason      = 'BlockedReason_ADF'         # Reason a task is blocked -> shown in the trackers
		FutWave            = 'FUTWave_ADF'               # FUT wave the PBI belongs to -> the Wave column of the trackers, Status and Mini Status
		FdsReviewGate      = 'FDSReviewGate_ADF'         # FDS review gate on the design PBI -> Status "FDS Review Gate" and Mini Status
		DevelopmentDetails = 'DevelopmentDetails_ADF'    # Development details on the design PBI -> Mini Status "Remarks"
	}
}
