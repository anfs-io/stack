// The Items plugin's controllers, on the ui's Stimulus application (core/ui's app.js exports it).
import { application } from "/app.js"
import FiltersController from "./filters_controller.js"
import ItemsController from "./items_controller.js"
import PaletteController from "./palette_controller.js"

application.register("items--filters", FiltersController)
application.register("items--items", ItemsController)
application.register("items--palette", PaletteController)
