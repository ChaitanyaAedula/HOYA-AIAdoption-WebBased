# Non-secret settings shared by auto-deployment-note.ps1 and auto-release-note.ps1.
# Precedence: command-line parameter > this file > default built into the script.
# Do not put tokens or credentials here; authentication stays in ado-config.ps1.
@{
	SharePoint = @{
		SiteUrl  = 'https://hoyagw.sharepoint.com/sites/GlobalERP-SynergyJointTeam'
		ListName = 'HOYA-ChangesetLibrary'
		# Tenant that owns the SharePoint site (hoya.com); the Az login used for ADO may be in another tenant.
		TenantId = 'bf781f77-403a-41b0-bc8d-aef742fcc54e'
		Api      = 'Graph'   # Graph | SharePointRest
	}

	# SharePoint column names used by both scripts.
	Columns = @{
		Changeset    = 'ChangesetNumber'   # changeset IDs
		KnownIssues  = 'KnownIssues'       # Word note: Known issues
		Prerequisites = 'Prerequisites'    # Word note: Prerequisites
	}

	Common = @{
		DevBranchName   = 'Dev'    # branch used to trace a changeset back to its Dev source
		MaxSourceSearch = 500      # max history entries searched for the source changeset (1-10000)
		ReportFormat    = 'Excel'  # Excel | Csv
	}

	# Name -> URL, plus alternate spellings found in SharePoint that resolve to that environment.
	Environments = @{
		'SIT'      = @{ Url = 'https://hsoglobal-sit.sandbox.operations.dynamics.com/';     Aliases = @() }
		'TST1'     = @{ Url = 'https://hsoglobal-tst1.sandbox.operations.dynamics.com/';    Aliases = @('FUT', 'FUTTST1', 'TST1ORFUT', 'HSOGLOBALTST1') }
		'DM'       = @{ Url = 'https://hsoglobal-dm.sandbox.operations.dynamics.com/';      Aliases = @('HSOGLOBALDM') }
		'PRE-GOLD' = @{ Url = 'https://hsoglobal-pregold.sandbox.operations.dynamics.com/'; Aliases = @('HSOGLOBALPREGOLD') }
		'GOLD'     = @{ Url = 'https://hsoglobal-gold.sandbox.operations.dynamics.com/';    Aliases = @('HSOGLOBALGOLD') }
	}

	Deployment = @{
		TimeZoneId = 'India Standard Time'
		NoteTitle  = 'HOYA Deployment Notes'

		# Optional columns searched (in order) for an ADO ID. Empty = the ID comes from the changeset's linked work items.
		AdoIdFields  = @()
		# The first capture group (or the whole match) is used as the ADO ID.
		AdoIdPattern = '(?<!\d)(\d{3,8})(?!\d)'

		# SharePoint column names read only by auto-deployment-note.ps1.
		Columns = @{
			CreatedOn           = 'CreatedOn'              # creation time in the report
			MergeDate           = 'MergeDate'              # merge date; an item without one is skipped
			DeploymentStatus    = 'DeploymentStatus'       # checked = already deployed, skipped
			DeploymentPlannedIn = 'Deployment Planned In'  # target environment(s) for the note
			MainBranchChangeset = 'MainBranchchangeset'    # Main changeset paired with ChangesetNumber
			Workstream          = 'Workstream'
			FDDNumber           = 'FDDNumber'
			MergeStatus         = 'Mergestatus'
		}

		# Text swapped inside the 		Word generator copied from auto-release-note.ps1.
				# 'From' must match that script exactly; auto-deployment-note.ps1 stops with an error if it does not.
		Wording = @(
			@{ From = "'Release Summary'"; To = "'Deployment Summary'" }
			@{ From = 'Release Version:'; To = 'Deployment Version:' }
			@{ From = 'Release Date:'; To = 'Planned Deployment Date:' }
			@{ From = 'Feature ID and Name release details'; To = 'Feature ID and Name deployment details' }
			@{ From = '${Name}_RelNotes_'; To = 'DeploymentNotes_' }
			@{ From = 'Word release note was not created'; To = 'Word deployment note was not created' }
		)
	}

	Release = @{
		TimeZoneId     = 'Singapore Standard Time'
		NoteTitle      = 'HOYA Release Notes'
		RunLookupCount = 15   # recent successful runs listed per pipeline (1-500)
	}
}
