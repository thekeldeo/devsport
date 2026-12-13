# Spec Delta

## MODIFIED Requirements

### Requirement: Menu bar popover acts as a quick launcher only
The Menu Bar popover SHALL display Saved Projects with `Start All`, `Stop All`, `Start`, `Stop`, and `Logs` controls, and SHALL NOT present inline project creation, import, export, deletion, history-to-project menus, or inline editor sheets, while allowing right-click `Edit Project...` and `Edit Process...` context-menu shortcuts that activate the Desktop App and open the editor sheet there.

#### Scenario: Menu bar displays quick-launch controls without project management menus
- **WHEN** the user opens the Menu Bar popover with Saved Projects and History items present
- **THEN** the popover shows `Start All`, `Stop All`, `Start`, `Stop`, and `Logs` controls for Saved Projects
- **THEN** the `+ Project` menu, inline editor sheets, project `...` export/delete menu, and history `+` project menu are absent from the popover

#### Scenario: Right-clicking a saved item in the Menu Bar popover hands off editing to the Desktop App
- **WHEN** the user right-clicks a Saved Project or Saved Process in the Menu Bar popover and chooses `Edit Project...` or `Edit Process...`
- **THEN** the system activates the Desktop App (`DevBar Console`) and opens the Saved Project editor sheet there without presenting a sheet inside the popover

### Requirement: Desktop App supports editing, exporting, and deleting Saved Projects
The Desktop App SHALL allow the user to edit a Saved Project's details (or a single Saved Process's details), export it to `mprocs.yaml`, or delete the Saved Project from Saved Project and Saved Process right-click context menus and the stopped Saved Process detail header.

#### Scenario: Editing a Saved Project from the Desktop App
- **WHEN** the user right-clicks a Saved Project header (or Saved Process) and chooses `Edit Project...`
- **THEN** the Saved Project editor sheet opens pre-populated with that project's processes

#### Scenario: Editing a single Saved Process from the Desktop App
- **WHEN** the user right-clicks a Saved Process row and chooses `Edit Process...` (or clicks `Edit Process...` in the stopped process detail header)
- **THEN** the editor sheet opens in single-process editing mode pre-populated with that process's configuration

#### Scenario: Deleting a Saved Project from the Desktop App
- **WHEN** the user right-clicks a Saved Project header and chooses `Delete Project`
- **THEN** the Saved Project is removed from persistence and disappears from both the Desktop App sidebar and Menu Bar popover
