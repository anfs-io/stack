# ruby_ui 1.6: the components

Read from the gem (`lib/ruby_ui/<dir>/`, `lib/generators/ruby_ui/dependencies.yml`). Each
directory's `<name>_docs.rb` is the usage example for this version; read it before using a
component you have not used here. The Stimulus identifier of a controller is
`ruby-ui--<name with dashes>` (`ruby-ui--theme-toggle`).

| Dir | Components (Kit names) | Stimulus controllers | JS package |
| --- | --- | --- | --- |
| accordion | Accordion, AccordionItem, AccordionTrigger, AccordionContent, AccordionIcon, AccordionDefaultTrigger/Content | accordion | motion |
| alert | Alert (`:warning`, `:success`, `:destructive`), AlertTitle, AlertDescription | | |
| alert_dialog | AlertDialog, AlertDialogTrigger, AlertDialogContent, AlertDialogHeader, AlertDialogTitle, AlertDialogDescription, AlertDialogFooter, AlertDialogCancel, AlertDialogAction | alert_dialog | |
| aspect_ratio | AspectRatio | | |
| avatar | Avatar, AvatarImage, AvatarFallback | avatar | |
| badge | Badge (`:primary`, `:secondary`, `:outline`, `:success`, `:warning`, `:destructive`, and Tailwind hues `:red`...`:rose`; sizes `:sm :md :lg`) | | |
| breadcrumb | Breadcrumb, BreadcrumbList, BreadcrumbItem, BreadcrumbLink, BreadcrumbPage, BreadcrumbSeparator, BreadcrumbEllipsis | | |
| bubble, message, message_scroller | chat bubbles and message lists | message_scroller | |
| button | Button (`:primary`, `:secondary`, `:outline`, `:ghost`, `:destructive`, `:link`; sizes `:sm :md :lg :xl`; `icon: true`) | | |
| calendar | Calendar and parts | calendar, calendar_input | mustache |
| card | Card, CardHeader, CardTitle, CardDescription, CardContent, CardFooter | | |
| carousel | Carousel and parts | carousel | embla-carousel |
| chart | Chart (`options:` a Chart.js config) | chart | chart.js |
| checkbox | Checkbox, CheckboxGroup | checkbox_group | |
| clipboard | Clipboard, ClipboardSource, ClipboardTrigger, ClipboardPopover | clipboard | @floating-ui/dom |
| codeblock | Codeblock | | (gem: rouge) |
| collapsible | Collapsible, CollapsibleTrigger, CollapsibleContent | collapsible | |
| combobox | Combobox, ComboboxTrigger, ComboboxPopover, ComboboxSearchInput, ComboboxList, ComboboxListGroup, ComboboxItem, ComboboxCheckbox, ComboboxRadio, ComboboxEmptyState, ComboboxBadge... | combobox | @floating-ui/dom |
| command | Command, CommandDialog, CommandInput, CommandList, CommandGroup, CommandItem, CommandEmpty | command, command_dialog | fuse.js |
| context_menu | ContextMenu and parts | context_menu | @floating-ui/dom |
| data_table | DataTable, DataTableToolbar, DataTableSearch, DataTablePerPageSelect, DataTableSortHead, DataTablePagination(Bar), DataTableRowCheckbox, DataTableSelectAllCheckbox, DataTableBulkActions, DataTableSelectionSummary, DataTableColumnToggle, DataTableExpandToggle, DataTableForm; adapters for pagy, kaminari, manual | data_table, data_table_search, data_table_column_visibility | |
| date_picker | DatePicker (Input + Popover + Calendar) | (theirs) | |
| dialog | Dialog, DialogTrigger, DialogContent, DialogHeader, DialogTitle, DialogDescription, DialogMiddle, DialogFooter | dialog | |
| dropdown_menu | DropdownMenu, DropdownMenuTrigger, DropdownMenuContent, DropdownMenuItem, DropdownMenuLabel, DropdownMenuSeparator | dropdown_menu | @floating-ui/dom |
| empty | Empty, EmptyHeader, EmptyMedia, EmptyTitle, EmptyDescription, EmptyContent | | |
| form | Form, FormField, FormFieldLabel, FormFieldHint, FormFieldError | form_field | |
| hover_card | HoverCard, HoverCardTrigger, HoverCardContent | hover_card | @floating-ui/dom |
| input, textarea, masked_input, input_otp | Input, Textarea, MaskedInput, InputOtp | masked_input, input_otp | maska (masked) |
| link | Link (button-like variants on `<a>`) | | |
| native_select | NativeSelect, NativeSelectOption, NativeSelectGroup | | |
| pagination | Pagination, PaginationContent, PaginationItem, PaginationEllipsis | | |
| popover | Popover, PopoverTrigger, PopoverContent | popover | @floating-ui/dom |
| progress, separator, skeleton, switch, radio_button | Progress, Separator, Skeleton, Switch, RadioButton | | |
| select | Select, SelectTrigger, SelectValue, SelectContent, SelectGroup, SelectLabel, SelectItem, SelectInput | select, select_item | @floating-ui/dom |
| sheet | Sheet, SheetTrigger, SheetContent (`side:`), SheetHeader, SheetTitle, SheetDescription, SheetMiddle, SheetFooter | sheet, sheet_content | |
| shortcut_key | ShortcutKey | | |
| sidebar | Sidebar, SidebarHeader/Content/Footer, SidebarGroup(+Label/Content/Action), SidebarMenu(+Item/Button/Action/Badge/Sub...), SidebarTrigger, SidebarInset, SidebarRail | sidebar | |
| table | Table, TableHeader, TableBody, TableFooter, TableRow, TableHead, TableCell, TableCaption | | |
| tabs | Tabs, TabsList, TabsTrigger, TabsContent | tabs | |
| theme_toggle | ThemeToggle (with Toggle) | theme_toggle | |
| toast | Toast (region and items) | toast, toaster | |
| toggle, toggle_group | Toggle, ToggleGroup, ToggleGroupItem | toggle, toggle_group | |
| tooltip | Tooltip, TooltipTrigger, TooltipContent | tooltip | @floating-ui/dom |
| typography | Heading, Text, InlineLink, InlineCode, TypographyBlockquote | | |

## Usage notes

```ruby
class Views::Contacts::Index < Views::Base   # Views::Base includes RubyUI
  def view_template
    div(class: "flex items-center justify-between gap-4") do
      Heading(level: 1) { "Contacts" }
      Link(href: new_contact_path, variant: :primary) { "New contact" }
    end
    if @contacts.empty?
      Empty do
        EmptyHeader do
          EmptyTitle { "No contacts yet" }
          EmptyDescription { "Add one, or import a CSV." }
        end
        EmptyContent { Link(href: new_contact_path) { "New contact" } }
      end
    else
      Table do
        TableHeader { TableRow { %w[Name Status Owner].each { TableHead { it } } } }
        TableBody do
          @contacts.each do |c|
            TableRow do
              TableCell { a(href: contact_path(c), class: "font-medium") { c.name } }
              TableCell { status_badge(c.status) }       # the one status mapping
              TableCell(class: "text-muted-foreground") { c.owner_name }
            end
          end
        end
      end
    end
  end
end
```

- **The status mapping**, once, in the base view or a component:

  ```ruby
  TONES = { "won" => :success, "lost" => :destructive, "stalled" => :warning }.freeze
  def status_badge(status) = Badge(variant: TONES.fetch(status, :outline), size: :sm) { status }
  ```

- **Wrap, don't fork.** An app-level component (`Components::PageHeader`, `StatusBadge`) that
  composes ruby_ui components is the place for the app's conventions. Edit a copied ruby_ui
  component (Rails) only for what `class:` and composition cannot do, and note it in the file.
- **`Link` vs `Button`**: navigation is a link (`Link(href:, variant:)`), an action a button
  (in a form, or `button_to` in Rails).
- **Icons**: ruby_ui draws its own inline SVGs; for app icons use one set (Lucide, Heroicons;
  `rails_icons` in Rails) and size them with the text (`size-4`).

## Known gaps in 1.6 (from anfs-ui, anfs-skck)

- **DataTableSearch**'s controller submits only on `input`: a select in the toolbar needs its
  own `change->` action (or a small controller) to submit the form.
- **DataTable**'s frame takes no attributes: render the `turbo-frame` yourself when you need
  `data-turbo-action="advance"` (so the URL follows sort and page).
- **Sort and page links target `_top`**: they leave the frame; set the frame target yourself if
  you want in-frame updates.
- **DataTableSortHead replaces `class`** instead of merging it: pass the full class you want.
- **The pagy adapter calls `pagy.items`**, gone in pagy 9 (`limit`): use the manual adapter or
  a patched one.
- **Table has no sorting** of its own; **Accordion** is div-based and needs `motion` (a table
  group by `tbody` needs your own); **Command** needs fuse.js (a dozen commands can be a small
  controller instead). anfs-ui kept its own sorting, `tbody` accordion, native `popover` help,
  tooltip and ⌘K palette for these reasons.
- **ruby_ui's `:root` theme** defines `--muted` as a background; an app whose existing CSS uses
  `--muted` for text must map tokens rather than load ruby_ui's block (references/setup.md).
- The **docs site is ahead of the gem**: a component listed on rubyui.com (Attachment) may not be
  in 1.6. Check the gem.
