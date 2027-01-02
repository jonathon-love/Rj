
# runs a script, and passes what it outputs to add(type, value), where type is
# one of 'source', 'text', 'html' or 'image'. returns any columns the script
# added to the data.
#
# this also runs in the system R, where neither Rj nor jmvcore is available, so
# it can only make use of base R and evaluate

evalScript <- function(script, data, echo, add, openNew) {

    # not a child of this function, so scripts don't see the variables in here
    env <- new.env(parent=parent.env(environment()))
    env$data <- data
    env$openNew <- openNew

    source_handler <- function(value) {
        value <- trimws(value$src)
        if (echo && value != '')
            add('source', value)
    }

    text_handler <- function(text) {
        add('text', text)
    }

    value_handler <- function(object) {

        if (inherits(object, 'ResultsElement'))
            object$print()
        else if (inherits(object, 'shiny.tag'))
            add('html', as.character(object))
        else
            add('text', utils::capture.output(object))

        # evaluate outputs whatever we visibly return, so character values would
        # appear a second time
        invisible(NULL)
    }

    graphics_handler <- function(plot) {
        add('image', plot)
    }

    handler <- evaluate::new_output_handler(
        source=source_handler,
        text=text_handler,
        value=value_handler,
        graphics=graphics_handler)

    # prevents a flashing window on windows
    options(device=function(...) grDevices::pdf(file=NULL, ...))

    evaluate::evaluate(
        input=script,
        envir=env,
        output_handler=handler,
        stop_on_error=2)

    columns <- list()
    if (is.data.frame(env$data)) {
        added <- setdiff(colnames(env$data), colnames(data))
        columns <- as.list(env$data)[added]
    }

    list(columns=columns, rowNames=rownames(env$data))
}

# returns an add() function (see above), which adds results to root

resultsAdder <- function(root) {

    options <- jmvcore::Options$new()
    count <- 0
    source <- NULL  # the element with the source code, if it was the last added

    add <- function(type, value) {

        if (type == 'source') {
            value <- paste0('> ', value)
            if ( ! is.null(source)) {
                source$setContent(paste0(source$content, '\n', value))
                return(invisible(NULL))
            }
        }

        count <<- count + 1
        name <- paste(count)

        if (type == 'image') {
            results <- jmvcore::Image$new(
                options=options,
                name=name,
                renderFun='.render',
                width=400,
                height=300)
        } else if (type == 'html') {
            results <- jmvcore::Html$new(options, name)
        } else {
            results <- jmvcore::Preformatted$new(options, name)
        }

        root$add(results)

        if (type == 'image')
            results$setState(value)
        else
            results$setContent(value)

        source <<- if (type == 'source') results

        invisible(NULL)
    }

    add
}

# adds the columns returned by evalScript() to root, so that jamovi adds them
# to the data set

addColumns <- function(root, columns, rowNames) {

    createdColumns <- jmvcore::OptionOutput$new('createdColumns')
    createdColumns$value <- list(value=TRUE, vars=character(), synced=character())
    options <- jmvcore::Options$new()
    options$.addOption(createdColumns)

    output <- jmvcore::Output$new(options, 'createdColumns', initInRun=TRUE)
    root$add(output)

    keys <- as.character(seq_along(columns))

    descs <- vapply(columns, function(column) {
        desc <- attr(column, 'jmv-desc')
        if (is.null(desc))
            desc <- ''
        desc
    }, '', USE.NAMES=FALSE)

    types <- vapply(columns, function(column) {
        if (is.numeric(column))
            'continuous'
        else if (is.ordered(column))
            'ordinal'
        else
            'nominal'
    }, '', USE.NAMES=FALSE)

    output$set(keys, as.character(names(columns)), descs, types)

    for (i in seq_along(columns))
        output$setValues(key=keys[i], columns[[i]])

    rowNums <- suppressWarnings(as.integer(rowNames))
    if ( ! any(is.na(rowNums)))
        output$setRowNums(rowNums)
}
