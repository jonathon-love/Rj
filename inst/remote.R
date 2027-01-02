
# runs a script in the system R. Rj provides everything we need in an .rds file,
# and we write everything the script produced to another. see .runSystemR()

if (Sys.info()['sysname'] == 'Windows') {
    invisible(Sys.setlocale('LC_ALL', '.UTF-8'))
} else {
    invisible(Sys.setlocale('LC_ALL', 'en_US.UTF-8'))
}

library('methods')  # necessary on windows for some reason

local({

    input <- readRDS(commandArgs(trailingOnly=TRUE)[1])

    items <- list()
    opened <- list()

    add <- function(type, value) {
        items[[length(items) + 1]] <<- list(type=type, value=value)
        invisible(NULL)
    }

    openNew <- function(data=NULL, title='') {
        # Rj opens these once the script has completed
        data <- as.data.frame(data)
        opened[[length(opened) + 1]] <<- list(data=data, title=title)
        invisible(NULL)
    }

    results <- tryCatch({

        # evaluate doesn't contain compiled code, so we can use jamovi's copy,
        # and nothing needs to be installed in the system R
        tryCatch(
            loadNamespace('evaluate', lib.loc=input$evaluatePath),
            error=function(e) {
                if ( ! requireNamespace('evaluate', quietly=TRUE))
                    stop('To use the system R from jamovi, the evaluate package must be installed', call.=FALSE)
            })

        input$evalScript(input$script, input$data, input$echo, add, openNew)

    }, error=function(e) list(error=conditionMessage(e)))

    results$items <- items
    results$opened <- opened

    # renamed once complete, so Rj never sees part of a file
    partPath <- paste0(input$outputPath, '.part')
    saveRDS(results, partPath, compress=FALSE)
    invisible(file.rename(partPath, input$outputPath))
})

if (Sys.info()['sysname'] == 'Windows') {
    # unload cli, as it can crash R when it exits
    try({
        cli_dll <- getLoadedDLLs()[['cli']]
        if ( ! is.null(cli_dll))
            dyn.unload(cli_dll[['path']])
    }, silent=TRUE)
}
