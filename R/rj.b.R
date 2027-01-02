
# the options which, when changed, require the script to be run again. changes
# to anything else (i.e. resizing an image) leave the existing results in place.
# this needs to match the clearWiths in rj.r.yaml and rjp.r.yaml
.clearWith <- c('code', 'run', 'R', 'vars', 'output')

RjClass <- R6::R6Class(
    "RjClass",
    inherit = RjBase,
    active=list(
        saveColumns=function() FALSE
    ),
    private = list(
        .recreateResults = function() {

            # the results are created by the script, so they don't exist when the
            # analysis is loaded, and jmvcore only restores results which exist.
            # here we recreate them (empty), so jmvcore can restore them

            path <- private$.statePathSource()
            Encoding(path) <- 'UTF-8'

            if ( ! base::file.exists(path))
                return()

            jmvcore:::initProtoBuf()

            conn <- file(path, open="rb", raw=TRUE)
            on.exit(close(conn), add=TRUE)

            pb <- jmvcore:::RProtoBuf_read(jamovi.coms.AnalysisResponse, conn)

            for (itemPB in pb$results$group$elements) {

                # jmvcore adds these itself
                if (itemPB$name %in% c('syntax', 'debug', '.weights'))
                    next()

                if ( ! is.null(self$results$get(itemPB$name)))
                    next()

                if (itemPB$has('preformatted')) {
                    item <- jmvcore::Preformatted$new(
                        self$options,
                        name=itemPB$name,
                        title=itemPB$title,
                        clearWith=.clearWith)
                } else if (itemPB$has('html')) {
                    item <- jmvcore::Html$new(
                        self$options,
                        name=itemPB$name,
                        title=itemPB$title,
                        clearWith=.clearWith)
                } else if (itemPB$has('image')) {
                    item <- jmvcore::Image$new(
                        self$options,
                        name=itemPB$name,
                        title=itemPB$title,
                        renderFun='.render',
                        clearWith=.clearWith)
                    # the size before any resizing by the user
                    item$setSize2(
                        widthM=itemPB$image$widthM,
                        heightM=itemPB$image$heightM,
                        widthB=itemPB$image$widthB,
                        heightB=itemPB$image$heightB)
                } else {
                    next()
                }

                self$results$add(item)
            }
        },
        .openNew = function(data=NULL, title='') {

            # provided to scripts as openNew(). opens the data in a new jamovi
            # window, but only when the user ran the script, rather than when it
            # runs again of its own accord (i.e. when the data is edited)

            data <- as.data.frame(data)  # so bad data is an error in the script

            if ( ! isTRUE(self$options$run))
                return(invisible(NULL))

            if (identical(title, ''))
                title <- NULL  # jamovi will provide one

            self$options$option('run')$perform(function(action) {
                list(data=data, title=title)
            })

            invisible(NULL)
        },
        .adoptImages = function() {

            # images created by the script have an options object of their own,
            # so can't see the sizes the user has resized them to. here we
            # replace them with equivalents which use the analysis' options

            for (name in self$results$itemNames) {
                image <- self$results$get(name)
                if ( ! inherits(image, 'Image'))
                    next()
                adopted <- jmvcore::Image$new(
                    self$options,
                    name=name,
                    title=image$title,
                    renderFun='.render',
                    width=image$width,
                    height=image$height,
                    clearWith=.clearWith)
                adopted$setState(image$state)
                self$results$add(adopted)
            }
        },
        .run = function() {

            # lastRun is filled when the script completes, and is cleared by
            # changes which require the script to be run again
            lastRun <- self$results$get('lastRun')
            if (lastRun$isFilled())
                return()

            self$results$clear()
            self$results$add(lastRun)

            code <- self$options$code
            echo <- self$options$output == 'echo'

            if (self$options$R == 'bundled') {

                eval(code, self$data, echo, self$results,
                     saveColumns=self$saveColumns,
                     openNew=private$.openNew)

            } else {

                scriptPath <- system.file('remote.R', package='Rj', mustWork=TRUE)
                outputPath <- tempfile()
                openPath <- tempfile()
                on.exit(unlink(c(outputPath, openPath), recursive=TRUE))

                datasetPath <- gsub('\\', '/', .datasetPath, fixed=TRUE)
                outputPath <- gsub('\\', '/', outputPath, fixed=TRUE)
                openPath <- gsub('\\', '/', openPath, fixed=TRUE)

                code <- gsub('\\', '\\\\', code, fixed=TRUE)
                code <- gsub('"', '\\"', code, fixed=TRUE)

                script <- readLines(scriptPath)
                script <- paste0(script, collapse='\n')
                script <- gsub('{{CODE}}', code, script, fixed=TRUE)
                script <- gsub('{{DATASET}}', datasetPath, script, fixed=TRUE)
                script <- gsub('{{OUTPATH}}', outputPath, script, fixed=TRUE)
                script <- gsub('{{OPENPATH}}', openPath, script, fixed=TRUE)
                script <- gsub('{{ECHO}}', echo, script, fixed=TRUE)

                columns <- self$options$get('vars')
                if (is.null(columns))
                    columns <- character()
                columns <- deparse1(columns)
                script <- gsub('{{COLUMNS}}', columns, script, fixed=TRUE)

                script <- gsub('{{SAVECOLUMNS}}', self$saveColumns, script, fixed=TRUE)

                R <- private$.findR()

                if (Sys.info()['sysname'] == 'Windows') {

                    # unload cli, as it can crash R when it exits
                    cleanupCode <- '
                        try({
                            cli_dll <- getLoadedDLLs()[["cli"]]
                            if (!is.null(cli_dll))
                                dyn.unload(cli_dll[["path"]])
                        }, silent=TRUE)
                        '

                    script <- paste0(script, cleanupCode)
                }

                result <- private$.runSystemR(R, script)

                for (line in result) {
                    if (jmvcore::startsWith(line, 'ERROR: ')) {

                        message <- substring(line, 8)
                        if (message == 'Memory segment version is too new')
                            message <- 'A newer version of jmvconnect is required'
                        if (message == 'Memory segment version is too old')
                            message <- 'A newer version of jamovi is required'
                        stop(message, call.=FALSE)
                    }
                }

                # the results are written last, so if they're there, the script
                # completed. (R's exit status isn't a reliable indication, because
                # it can crash while exiting)
                if ( ! file.exists(outputPath)) {
                    output <- paste(tail(result, 5), collapse='\n')
                    stop(paste0('System R stopped without returning any results\n', output), call.=FALSE)
                }

                results <- readRDS(file=outputPath)
                for (item in results$items)
                    self$results$add(item)

                for (path in sort(list.files(openPath, full.names=TRUE))) {
                    dataset <- readRDS(path)
                    private$.openNew(dataset$data, dataset$title)
                }

                # options <- jmvcore::Options$new();
                # text <- jmvcore::Preformatted$new(options, 'output');
                # self$results$add(text)
                #
                # text$setContent(result)
            }

            private$.adoptImages()
            lastRun$setContent('complete')
        },
        .render=function(image, ...) {
            recordedPlot <- image$state

            for (i in seq_along(recordedPlot[[1]])) {
                symbol <- recordedPlot[[1]][[i]][[2]][[1]]
                if ('NativeSymbolInfo' %in% class(symbol)) {
                    if (is.null(symbol$package)) {
                        name <- symbol$dll[['name']]
                    } else {
                        name <- symbol$package[['name']]
                    }
                    dll <- getLoadedDLLs()[[name]]
                    nativeSymbol <- getNativeSymbolInfo(
                        name = symbol$name,
                        PACKAGE = dll,
                        withRegistrationInfo = TRUE)
                    recordedPlot[[1]][[i]][[2]][[1]] <- nativeSymbol
                }
            }

            print(recordedPlot)
            TRUE
        },
        .runSystemR = function(R, script) {

            # runs the script with the system R, and returns the lines it output.
            # we wait with checkpoints, so that the user can interrupt it

            env <- Sys.getenv()
            env <- env[ ! names(env) %in% c(
                'R_HOME',
                'R_ENVIRON',
                'R_PROFILE',
                'R_PROFILE_USER',
                'R_ENVIRON_USER',
                'R_LIBS_SITE',
                'R_LIBS_USER',
                'R_LIBS',
                'R_USER',
                'HOME')]

            if (Sys.info()['sysname'] == 'Windows') {
                if (package_version(R$rcv) > package_version('4.1.3'))
                    env[['R_LIBS_USER']] <- file.path(rappdirs::user_data_dir(), 'R', 'win-library', '%v')
                else
                    env[['R_LIBS_USER']] <- file.path(Sys.getenv('USERPROFILE'), 'Documents', 'R', 'win-library', '%v')
            } else if (Sys.getenv('PATH') == '') {
                # the jamovi engine can have an empty PATH, but R needs one
                # to clean up its temp directory when it exits
                env[['PATH']] <- '/usr/bin:/bin:/usr/sbin:/sbin'
            }

            # when R's killed it can't clean up its own temp directory, so we have
            # it put it inside one of ours, which we can
            tempPath <- tempfile()
            dir.create(tempPath)
            on.exit(unlink(tempPath, recursive=TRUE))
            env[['TMPDIR']] <- tempPath

            scriptPath <- file.path(tempPath, 'script.R')
            outputPath <- file.path(tempPath, 'output.txt')

            writeLines(enc2utf8(script), scriptPath, useBytes=TRUE)

            command <- R$path
            args <- c('--no-save', '--no-restore', '--slave')
            stdin <- scriptPath

            if (Sys.info()['sysname'] == 'Windows') {
                # R.exe runs Rterm.exe through cmd.exe, but only the process we
                # start ourselves ends with jamovi, so it needs to be Rterm.
                # (Rterm hangs if it's given the script through stdin)
                command <- file.path(dirname(command), 'Rterm.exe')
                args <- c(args, '-f', scriptPath)
                stdin <- NULL
            }

            process <- processx::process$new(
                command=command,
                args=args,
                stdin=stdin,
                stdout=outputPath,
                stderr='2>&1',
                env=env,
                cleanup_tree=TRUE,
                supervise=Sys.info()['sysname'] != 'Windows',  # so R ends with jamovi
                windows_hide_window=TRUE)
            on.exit({
                # kill_tree() can miss programs started by the script (under
                # macOS, it can't identify the system's own, i.e. ping), so we
                # kill R's process group too. R is always the leader of its own
                if (Sys.info()['sysname'] != 'Windows' && process$is_alive())
                    system2('kill', c('-s', 'KILL', '--', -process$get_pid()), stdout=FALSE, stderr=FALSE)
                process$kill_tree()
                # windows can't delete the files R has open until it's gone
                process$wait(timeout=2000)
            }, add=TRUE, after=FALSE)

            while (process$is_alive()) {
                process$wait(timeout=200)
                private$.checkpoint(flush=FALSE)
            }

            readLines(outputPath, warn=FALSE, encoding='UTF-8')
        },
        .findR = function() {

            os <- Sys.info()[['sysname']]

            if (os == 'Darwin') {
                version <- Sys.readlink('/Library/Frameworks/R.framework/Versions/Current')
                path <- file.path('/Library/Frameworks/R.framework/Versions', version)
                path <- file.path(path, 'Resources', 'bin', 'R')

                if (file.exists(path))
                    return(list(path = path))
                if (file.exists('/usr/bin/R'))
                    return(list(path = '/usr/bin/R'))
                if (file.exists('/usr/local/bin/R'))
                    return(list(path = '/usr/local/bin/R'))
                if (file.exists('/opt/local/bin/R'))
                    return(list(path = '/opt/local/bin/R'))

            } else if (os == 'Windows') {

                # Try HKEY_LOCAL_MACHINE first
                regHLM <- file.path("SOFTWARE", "R-core", "R64", fsep = "\\")
                entries <- try(readRegistry(regHLM,
                                            hive = "HLM",
                                            maxdepth = 2,
                                            view = "64-bit"))

                # If not found, try HKEY_CURRENT_USER
                if (inherits(entries, 'try-error')) {
                    regHCU <- file.path("SOFTWARE", "R-core", "R64", fsep = "\\")
                    entries <- try(readRegistry(regHCU,
                                                hive = "HCU",
                                                maxdepth = 2,
                                                view = "64-bit"))
                }

                # If entries are invalid or missing
                if (inherits(entries, 'try-error')) {
                    stop("Could not find R installation in the Windows registry (HLM or HCU)")
                }

                # Extract version and path
                rcv <- entries$`Current Version`
                path <- file.path(entries$InstallPath, "bin", "x64", "R.exe")

                # If InstallPath is nested, check for alternate structure
                if (is.null(entries$InstallPath) && !is.null(entries[[1]])) {
                    installPath <- entries[[1]]$InstallPath
                    dirs <- strsplit(installPath, split='\\', fixed=TRUE)[[1]]
                    rDir <- dirs[length(dirs)]
                    rcv <- strsplit(rDir, '-', fixed=TRUE)[[1]][2]  # R-4.5.2 => 4.5.2
                    path <- file.path(installPath, "bin", "x64", "R.exe")
                }

                # Normalize the path for Windows
                path <- gsub("/", "\\", path, fixed = TRUE)

                # Validate the path
                if (file.exists(path)) {
                    return(list(path = path, rcv = rcv))
                }

                stop("Could not locate R.exe at the specified registry path")

            } else {  # For Linux and other Unix-like systems
                path <- system2('which', args = 'R', stdout = TRUE)
                if (file.exists(path))
                    return(list(path = path))
                if (file.exists('/usr/bin/R'))
                    return(list(path = '/usr/bin/R'))
                if (file.exists('/usr/local/bin/R'))
                    return(list(path = '/usr/local/bin/R'))
            }

            stop('Could not find system R')
        }),
    public=list(
        asSource=function() {
            if ( ! self$options$output == 'echo')
                return(self$options$code)
            else
                return('')
        },
        .load=function(vChanges=character()) {
            private$.recreateResults()
            super$.load(vChanges)
        })
)
