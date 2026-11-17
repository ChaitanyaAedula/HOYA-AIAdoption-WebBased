# Settings for car-report-helper.ps1 (CAR report: first check-in of every D365 F&O object, linked to its PBI).
# To reuse the report for another project, change only the values in this file. The purpose of each setting is on its right.
# Precedence: command-line parameter (-BranchPath) > this file.
# Do not put tokens or credentials here; Azure DevOps sign-in and the organization/project stay in ado-config.ps1.
@{
	BranchPath = '$/HSO Global ERP/Trunk/Dev'    # TFVC branch whose models and objects are scanned

	# Which PBIs fill the PBI ID / PBI Title / Assigned To / FUT Wave / Area Path columns.
	Pbi = @{
		WorkItemType   = 'Product Backlog Item'                                                                                    # Work item type of the PBIs that are linked to objects
		ExcludedStates = @('Removed')                                                                                              # PBIs in these states are ignored
		FilterField    = 'MethodOne_ADF'                                                                                           # Custom field PBIs are filtered on; '' = no filter
		FilterValue    = 'Build, Fix, Unit & Assembly Test Components'                                                             # Exact value (case-sensitive) FilterField must have for a PBI to be used
		WaveField      = 'FUTWAVE_ADF'                                                                                             # Custom field holding the FUT wave; '' = leave the FUT Wave column empty
		MatchField     = 'System.Title'                                                                                            # Field whose text must contain an object's FDS ID to link the PBI to it; any field works, e.g. 'System.Tags' or a custom field name
		Fields         = @('System.Id', 'System.WorkItemType', 'System.State', 'System.Title', 'System.AssignedTo', 'System.AreaPath')   # Fields fetched for each PBI; the filter, wave and match fields above are added automatically
	}

	# How the FDS ID is worked out from the check-in comment (then from the project name).
	# Order: DataMigration, Aliases, Special, then GenericPattern; Fallback if nothing matches.
	FdsId = @{
		DataMigration   = @{ Name = 'DM'; Pattern = '(?i)(?<![A-Z0-9])DM(?:TASKS?|(?=[_\s-])|$)' }                                 # A comment matching Pattern becomes Name (data-migration check-ins); Pattern = '' turns this off
		Aliases         = @(                                                                                                      # Any token, optionally followed by a 2-digit number, becomes Name or Name_<nn> (e.g. OTC_06 -> O2C_06)
			@{ Name = 'O2C'; Tokens = @('O2C', 'OTC', '0TC', '02C') }                                                              # Spellings of the same area (including common typos) that all mean O2C
		)
		Special         = @(                                                                                                      # Pattern is matched as a whole token (not inside longer text); Result replaces it
			@{ Pattern = 'SCM[_-]02'; Result = 'O2C_02' }                                                                          # SCM_02 is really O2C_02
		)
		IgnoredPrefixes = @('BUG', 'DEV', 'FUT', 'GLB', 'HGL', 'REL', 'SCM', 'SIT', 'UAT', 'UT')                                   # Prefixes that are not FDS areas (bugs, test phases, releases); the last <prefix>_<nn> in the text with an allowed prefix wins
		GenericPattern  = '(?i)(?<![A-Z0-9])(?<prefix>[A-Z][A-Z0-9]{1,5})[_-](?<number>\d{2})(?![A-Z0-9])'                       # Regex for any <prefix>_<nn> token (2-6 character prefix, 2-digit number); must define the named groups 'prefix' and 'number'
		Fallback        = 'UNSPECIFIED'                                                                                           # FDS ID shown when none can be found in the comment or the project name
	}
}
