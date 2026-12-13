# desktop-project-management Specification

## Purpose

Moves Saved Project creation, editing, importing, exporting, and deletion into the Desktop App while keeping the Menu Bar popover focused as a quick launcher for existing projects.

## Requirements

### Requirement: Menu bar popover acts as a quick launcher only
The Menu Bar popover SHALL display Saved Projects with `Start All`, `Stop All`, `Start`, `Stop`, and `Logs` controls, and SHALL NOT present project creation, import, editing, export, deletion, or history-to-project menus or editor sheets.

#### Scenario: Menu bar displays quick-launch controls without project management menus
- **WHEN** the user opens the Menu Bar popover with Saved Projects and History items present
- **THEN** the popover shows `Start All`, `Stop All`, `Start`, `Stop`, and `Logs` controls for Saved Projects
- **THEN** the `+ Project` menu, project `...` edit/export/delete menu, and history `+` project menu are absent

### Requirement: Desktop App provides Saved Project creation and import
The Desktop App sidebar toolbar SHALL provide a `+ Project` menu with `New Project...` and `Import mprocs.yaml...` actions that open the project editor sheet or file importer inside the Desktop App.

#### Scenario: User creates a new Saved Project in the Desktop App
- **WHEN** the user clicks `+ Project` -> `New Project...` in the Desktop App toolbar and saves a valid project
- **THEN** the Saved Project is persisted and appears in the Desktop App Saved Projects sidebar section

#### Scenario: User imports an mprocs configuration in the Desktop App
- **WHEN** the user clicks `+ Project` -> `Import mprocs.yaml...` and selects a valid `mprocs.yaml` file
- **THEN** the imported Saved Project is persisted and appears in the Desktop App Saved Projects sidebar section

### Requirement: Desktop App displays Saved Projects in the sidebar
The Desktop App sidebar SHALL render a Saved Projects section above live running groups, displaying every Saved Project with both its running and stopped processes.

#### Scenario: Selecting a running saved process opens its live logs
- **WHEN** the user selects a single running saved process in the Saved Projects sidebar section
- **THEN** the detail pane displays the live log stream and runtime metadata for that process

#### Scenario: Selecting a stopped saved process shows configuration and launch control
- **WHEN** the user selects a single stopped saved process in the Saved Projects sidebar section
- **THEN** the detail pane displays its configured command, working directory, optional port, a `Start` button, and any retained supervised logs

### Requirement: Desktop App supports editing, exporting, and deleting Saved Projects
The Desktop App SHALL allow the user to edit a Saved Project's details, export it to `mprocs.yaml`, or delete the Saved Project from the Saved Project header's right-click context menu.

#### Scenario: Editing a Saved Project from the Desktop App
- **WHEN** the user right-clicks a Saved Project header and chooses `Edit...`
- **THEN** the Saved Project editor sheet opens pre-populated with that project's processes

#### Scenario: Deleting a Saved Project from the Desktop App
- **WHEN** the user right-clicks a Saved Project header and chooses `Delete Project`
- **THEN** the Saved Project is removed from persistence and disappears from both the Desktop App sidebar and Menu Bar popover
