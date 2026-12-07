# Settings for deployment-status.ps1 (Dev -> Main -> SIT changeset tracking).
# Do not put tokens or credentials here; authentication stays in ado-config.ps1.
@{
	# TFVC branch paths. Changesets are listed from Dev; Main and SIT changesets are matched through merge history.
	Branches = @{
		Dev  = '$/HSO Global ERP/Trunk/Dev'
		Main = '$/HSO Global ERP/Trunk/Main'
		SIT  = '$/HSO Global ERP/Trunk/SIT-T3'
	}

	# Work item fields (reference names).
	Fields = @{
		RootCause  = 'Microsoft.VSTS.CMMI.RootCause'
		BuildStatus = 'Custom.BuildStatus_ADF'   # PBI only; blank for other work item types
		FDSID      = 'Custom.FDSID_ADF'
		CreatedDate = 'System.CreatedDate'
		ClosedDate = 'Microsoft.VSTS.Common.ClosedDate'
	}

	# A work item of one of these types is reported as is; any other type (e.g. Task) is walked up to its parent of one of these types.
	TargetTypes = @('Product Backlog Item', 'Bug')

	# Linked work items of these types are skipped (code review requests are not deliverable items).
	IgnoredTypes = @('Code Review Request', 'Code Review Response')

	TimeZoneId = 'Singapore Standard Time'   # used for Created/Closed dates and the report timestamp

	MaxParentLevels      = 3     # parent hops followed from a Task
	MaxChangesPerChangeset = 5000 # changes read per changeset when matching merges
	PageSize             = 256   # changesets per history request (max 256)
	NotDeployedText      = 'Not deployed'
}
