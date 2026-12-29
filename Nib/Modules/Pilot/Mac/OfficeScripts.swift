import Foundation

/// The AppleScripts that read and change a document in Word, PowerPoint and Excel. Each gets
/// one order as arguments, `verb place text text`, never as part of the script itself: what
/// a model writes can't become a command here.
///
/// `read` answers with a line for each thing, as `WorkPage` reads it; an order answers with
/// what it did, and anything that can't be done is an error with the reason.
nonisolated enum OfficeScripts {
    static func source(_ app: WorkApp) -> String? {
        switch app {
        case .word: common + word
        case .powerpoint: common + powerpoint
        case .excel: common + excel
        case .figma: nil
        }
    }

    /// Excel has a word `tab` of its own, so the character gets another name.
    private static let common = #"""
        property theTab : character id 9

        on tidy(someText)
            set AppleScript's text item delimiters to {return & linefeed, return, linefeed, theTab, character id 11, character id 7}
            set theParts to text items of (someText as text)
            set AppleScript's text item delimiters to " / "
            set theLine to theParts as text
            set AppleScript's text item delimiters to ""
            repeat while theLine ends with " / "
                if (count of theLine) < 4 then return ""
                set theLine to text 1 thru -4 of theLine
            end repeat
            return theLine
        end tidy

        on splitText(someText, aMark)
            set AppleScript's text item delimiters to aMark
            set theParts to text items of someText
            set AppleScript's text item delimiters to ""
            return theParts
        end splitText

        on joinTexts(someTexts, aMark)
            set AppleScript's text item delimiters to aMark
            set theLine to someTexts as text
            set AppleScript's text item delimiters to ""
            return theLine
        end joinTexts

        on trimmed(someText)
            set theLine to someText
            repeat while theLine starts with " "
                if (count of theLine) is 1 then return ""
                set theLine to text 2 thru -1 of theLine
            end repeat
            repeat while theLine ends with " "
                set theLine to text 1 thru -2 of theLine
            end repeat
            return theLine
        end trimmed

        on cellsOf(aRow)
            set theCells to {}
            repeat with aPiece in my splitText(aRow, "|")
                set end of theCells to my trimmed(aPiece as text)
            end repeat
            return theCells
        end cellsOf

        -- What is in the document, without what is selected or in front.
        on contentsOnly(aRecord)
            set theLines to {}
            repeat with aLine in my splitText(aRecord, linefeed)
                if (aLine as text) starts with "item" then set end of theLines to aLine as text
            end repeat
            return my joinTexts(theLines, linefeed)
        end contentsOnly

        on fileText(aPath)
            try
                return read (POSIX file aPath) as «class utf8»
            on error number -39 -- empty
                return ""
            end try
        end fileText

        -- Down to the capitals. Not inside a "tell": Word has a "case" of its own.
        on isSame(oneText, otherText)
            considering case
                return oneText is otherText
            end considering
        end isSame

        on writeFile(aPath, someText)
            set aFile to open for access (POSIX file aPath) with write permission
            set eof aFile to 0
            write someText to aFile as «class utf8»
            close access aFile
        end writeFile

        -- "keep <file> <order…>": first writes down what is in the document, to get back to.
        on withoutKeep(theArguments, isOpen)
            if item 1 of theArguments is not "keep" then return theArguments
            set aRecord to ""
            if isOpen then set aRecord to my contentsOnly(my readAll())
            my writeFile(item 2 of theArguments, aRecord)
            return items 3 thru -1 of theArguments
        end withoutKeep

        """#

    private static let word = #"""
        on run argv
            tell application "Microsoft Word" to set isOpen to (count of documents) > 0
            set theOrder to my withoutKeep(argv, isOpen)
            set theVerb to item 1 of theOrder
            set thePlace to ""
            if (count of theOrder) > 1 then set thePlace to item 2 of theOrder
            set theTexts to {}
            if (count of theOrder) > 2 then set theTexts to items 3 thru -1 of theOrder
            tell application "Microsoft Word"
                if theVerb is "new" or (count of documents) is 0 then
                    if theVerb is "read" then return "name" & theTab & "No document yet"
                    if theVerb is not "new" and theVerb is not "add" and theVerb is not "heading" then error "There is no document open"
                    make new document
                    if theVerb is "new" then return ""
                end if
                if theVerb is "read" then return my readAll()
            end tell
            return my doOrder(theVerb, thePlace, theTexts)
        end run

        on levelOf(aLevel)
            set aName to aLevel as text
            if aName contains "level1" or aName contains "level 1" then return "heading1"
            if aName contains "level2" or aName contains "level 2" then return "heading2"
            if aName contains "level3" or aName contains "level 3" then return "heading3"
            if aName contains "body" then return ""
            if aName contains "level" then return "heading3"
            return ""
        end levelOf

        on readAll()
            set theLines to {}
            tell application "Microsoft Word"
                set aDocument to active document
                set end of theLines to "name" & theTab & name of aDocument
                set aTotal to count of paragraphs of aDocument
                set aStart to selection start of selection
                set anEnd to selection end of selection
                if anEnd > aStart then
                    set aText to content of selection
                    if (count of aText) > 300 then set aText to (text 1 thru 300 of aText) & "…"
                    set end of theLines to "fact" & theTab & "Selected: “" & my tidy(aText) & "”"
                end if
                -- One question for everything at once is many times quicker than one for each paragraph.
                set theTexts to {}
                set theLevels to {}
                try
                    set theTexts to content of text object of every paragraph of aDocument
                    set theLevels to outline level of every paragraph of aDocument
                end try
                if (count of theTexts) is not aTotal then
                    set theTexts to {}
                    repeat with anIndex from 1 to aTotal
                        set end of theTexts to content of text object of paragraph anIndex of aDocument
                    end repeat
                end if
                set aSpot to 0
                repeat with anIndex from 1 to aTotal
                    set aText to item anIndex of theTexts
                    if aText is missing value then set aText to ""
                    set aKind to ""
                    if (count of theLevels) is aTotal then set aKind to my levelOf(item anIndex of theLevels)
                    if aText contains (character id 7) then set aKind to "cell"
                    if my tidy(aText) is not "" then set end of theLines to "item" & theTab & anIndex & theTab & aKind & theTab & my tidy(aText)
                    set aNext to aSpot + (count of aText)
                    if anIndex ≤ aTotal and aSpot < anEnd and aNext > aStart and anEnd > aStart then set end of theLines to "here" & theTab & anIndex
                    if anEnd is aStart and aStart ≥ aSpot and aStart < aNext then set end of theLines to "here" & theTab & anIndex
                    set aSpot to aNext
                end repeat
            end tell
            return my joinTexts(theLines, linefeed)
        end readAll

        on builtin(aName)
            tell application "Microsoft Word"
                if aName is "heading1" then return style heading1
                if aName is "heading2" then return style heading2
                if aName is "heading3" then return style heading3
                if aName is "title" then return style title
                if aName is "bullets" then return style list bullet
                if aName is "numbers" then return style list number
                if aName is "quote" then return style body text indent
                return style normal
            end tell
        end builtin

        on paragraphNumber(aPlace)
            tell application "Microsoft Word"
                set aTotal to count of paragraphs of active document
                if aPlace is "end" then return aTotal
                if aPlace is "here" or aPlace is "selection" then
                    set anEnd to selection end of selection
                    set aRange to create range active document start 0 end anEnd
                    set aNumber to count of paragraphs of aRange
                    if aNumber < 1 then set aNumber to 1
                    return aNumber
                end if
                set aNumber to aPlace as integer
                if aNumber > aTotal then error "There is no paragraph " & aNumber
                return aNumber
            end tell
        end paragraphNumber

        -- Word can swallow a text without a word about it, in a document that is read-only.
        on putText(aSpot, aText)
            if aText is "" then return
            tell application "Microsoft Word"
                set aLength to end of content of text object of active document
                insert text aText at (create range active document start aSpot end aSpot)
                if (end of content of text object of active document) is not aLength then return
                set content of (create range active document start aSpot end aSpot) to aText
                if (end of content of text object of active document) is not aLength then return
            end tell
            error "Word doesn't take any text here. Is this document read-only?"
        end putText

        on putCursor(aSpot)
            tell application "Microsoft Word"
                try
                    select (create range active document start aSpot end aSpot)
                on error
                    set selection start of selection to aSpot
                    set selection end of selection to aSpot
                end try
            end tell
        end putCursor

        -- New paragraphs after paragraph `aNumber`, 0 for the top. Gives the number of the first one.
        on addAfter(aNumber, someTexts, aStyle)
            set aText to my joinTexts(someTexts, return)
            tell application "Microsoft Word"
                set aDocument to active document
                set aTotal to count of paragraphs of aDocument
                -- An empty document, or an empty last line, is filled instead of followed.
                if aNumber > 0 then
                    set oldText to content of text object of paragraph aNumber of aDocument
                    if oldText is return and (aNumber is aTotal) then
                        my putText(start of content of text object of paragraph aNumber of aDocument, aText)
                        set firstOne to aNumber
                    else
                        set aSpot to end of content of text object of paragraph aNumber of aDocument
                        if aNumber is aTotal then
                            my putText(aSpot - 1, return & aText)
                        else
                            my putText(aSpot, aText & return)
                        end if
                        set firstOne to aNumber + 1
                    end if
                else
                    my putText(0, aText & return)
                    set firstOne to 1
                end if
                repeat with anIndex from firstOne to firstOne + (count of someTexts) - 1
                    set style of paragraph anIndex of aDocument to aStyle
                end repeat
            end tell
            return firstOne
        end addAfter

        on bringUp(aNumber)
            tell application "Microsoft Word"
                try
                    my putCursor(start of content of text object of paragraph aNumber of active document)
                end try
            end tell
        end bringUp

        on textRange(aNumber)
            tell application "Microsoft Word"
                set aRange to text object of paragraph aNumber of active document
                return create range active document start (start of content of aRange) end ((end of content of aRange) - 1)
            end tell
        end textRange

        on doOrder(theVerb, thePlace, theTexts)
            set theWords to my splitText(thePlace, " ")
            tell application "Microsoft Word"
                set aDocument to active document
                -- Only the document of Nib's own test, which was never saved.
                if theVerb is "close" then
                    if name of aDocument is not thePlace then error "Another document is in front"
                    if path of aDocument is not in {"", missing value} then error "This document was saved before"
                    close aDocument saving no
                    return "Closed"
                end if
                if theVerb is "add" then
                    set aNumber to 0
                    if thePlace is not "0" then set aNumber to my paragraphNumber(thePlace)
                    set aNew to my addAfter(aNumber, theTexts, style normal)
                    my bringUp(aNew)
                    return "Paragraph " & aNew
                end if
                if theVerb is "heading" then
                    set aNumber to 0
                    if item 1 of theWords is not "0" then set aNumber to my paragraphNumber(item 1 of theWords)
                    set aNew to my addAfter(aNumber, theTexts, my builtin("heading" & item 2 of theWords))
                    if thePlace starts with "here" then
                        set aSpot to (end of content of text object of paragraph aNew of aDocument) - 1
                        my putCursor(aSpot)
                    else
                        my bringUp(aNew)
                    end if
                    return "Paragraph " & aNew
                end if
                if theVerb is "bullets" then
                    set aNumber to 0
                    if thePlace is not "0" then set aNumber to my paragraphNumber(thePlace)
                    return "Paragraph " & my addAfter(aNumber, theTexts, style list bullet)
                end if
                if theVerb is "table" then
                    set aNumber to 0
                    if thePlace is not "0" then set aNumber to my paragraphNumber(thePlace)
                    return my addTable(aNumber, theTexts)
                end if
                if theVerb is "text" then
                    set content of my textRange(my paragraphNumber(thePlace)) to item 1 of theTexts
                    return "Changed"
                end if
                if theVerb is "style" then
                    set aStyle to my builtin(item 2 of theWords)
                    if item 1 of theWords is "selection" then
                        set aCount to count of paragraphs of selection
                        repeat with anIndex from 1 to aCount
                            set style of paragraph anIndex of selection to aStyle
                        end repeat
                        return "Changed"
                    end if
                    set theEnds to my splitText(item 1 of theWords, "-")
                    repeat with aNumber from (item 1 of theEnds) as integer to (item -1 of theEnds) as integer
                        set style of paragraph aNumber of aDocument to aStyle
                    end repeat
                    return "Changed"
                end if
                if theVerb is "comment" then
                    if thePlace is "selection" then
                        set aRange to text object of selection
                        if (selection end of selection) is (selection start of selection) then set aRange to my textRange(my paragraphNumber("here"))
                    else
                        set aRange to my textRange(my paragraphNumber(thePlace))
                    end if
                    make new Word comment at aRange with properties {comment text:item 1 of theTexts}
                    return "Comment added"
                end if
                if theVerb is "delete" then
                    set theEnds to my splitText(thePlace, "-")
                    set firstOne to text object of paragraph ((item 1 of theEnds) as integer) of aDocument
                    set lastOne to text object of paragraph ((item -1 of theEnds) as integer) of aDocument
                    set content of (create range aDocument start (start of content of firstOne) end (end of content of lastOne)) to ""
                    return "Deleted"
                end if
                if theVerb is "replace" then
                    set oldText to item 1 of theTexts
                    set aWhole to content of text object of aDocument
                    set aCount to (count of my splitText(aWhole, oldText)) - 1
                    if aCount < 1 then error "“" & oldText & "” isn't in this document"
                    set aFind to find object of text object of aDocument
                    clear formatting aFind
                    clear formatting replacement of aFind
                    execute find aFind find text oldText replace with (item 2 of theTexts) replace replace all wrap find find continue match case false
                    return aCount as text
                end if
                if theVerb is "count" then
                    if thePlace is "pages" then return (compute statistics aDocument statistic statistic pages) as text
                    if thePlace is "characters" then return (compute statistics aDocument statistic statistic characters with spaces) as text
                    return (compute statistics aDocument statistic statistic words) as text
                end if
                if theVerb is "track" then
                    if thePlace is "accept" then
                        accept all revisions aDocument
                        return "Accepted"
                    end if
                    set track revisions of aDocument to (thePlace is "on")
                    return "Track changes " & thePlace
                end if
                if theVerb is "contents" then
                    if thePlace is "update" then
                        if (count of tables of contents of aDocument) is 0 then error "There is no table of contents yet"
                        repeat with anIndex from 1 to count of tables of contents of aDocument
                            update (table of contents anIndex of aDocument)
                        end repeat
                        return "Updated"
                    end if
                    set aNumber to 0
                    if thePlace is not "0" then set aNumber to my paragraphNumber(thePlace)
                    set aNew to my addAfter(aNumber, {""}, style normal)
                    make new table of contents at aDocument with properties {text object:my textRange(aNew), use heading styles:true, upper heading level:1, lower heading level:3}
                    return "Added"
                end if
                if theVerb is "break" then
                    insert break at text object of selection break type page break
                    return "Added"
                end if
                if theVerb is "undo" then
                    undo aDocument times (thePlace as integer)
                    if (count of theTexts) is 0 then return "Undone"
                    -- One order can be several steps: on until everything is as it was.
                    set aGoal to my fileText(item 1 of theTexts)
                    set extraSteps to 0
                    repeat until my isSame(my contentsOnly(my readAll()), aGoal)
                        if extraSteps ≥ 30 then
                            redo aDocument times extraSteps
                            return "Partly"
                        end if
                        undo aDocument times 1
                        set extraSteps to extraSteps + 1
                    end repeat
                    return "Undone"
                end if
                if theVerb is "go" then
                    if thePlace is "start" then
                        my putCursor(0)
                    else if thePlace is "end" then
                        my putCursor((end of content of text object of aDocument) - 1)
                    else if thePlace starts with "page " then
                        set aSpot to navigate (text object of aDocument) to goto a page item position absolute count ((item 2 of theWords) as integer)
                        my putCursor(start of content of aSpot)
                    else
                        set aName to thePlace
                        if (count of theTexts) > 0 then set aName to item 1 of theTexts
                        repeat with isStrict in {true, false}
                            repeat with anIndex from 1 to count of paragraphs of aDocument
                                if my levelOf(outline level of paragraph anIndex of aDocument) is not "" or not (isStrict as boolean) then
                                    set aText to content of text object of paragraph anIndex of aDocument
                                    if aText contains aName then
                                        my bringUp(anIndex)
                                        return my tidy(aText)
                                    end if
                                end if
                            end repeat
                        end repeat
                        error "There is no heading “" & aName & "”"
                    end if
                    return "There"
                end if
                if theVerb is "size" or theVerb is "font" or theVerb is "colour" or theVerb is "align" then
                    if theVerb is "align" then
                        set anAlignment to align paragraph left
                        if thePlace is "center" or thePlace is "middle" then set anAlignment to align paragraph center
                        if thePlace is "right" then set anAlignment to align paragraph right
                        if thePlace is "spread horizontal" then set anAlignment to align paragraph justify
                        set alignment of paragraph format of selection to anAlignment
                        return "Aligned"
                    end if
                    set aFont to font object of selection
                    if theVerb is "font" then
                        set name of aFont to item 1 of theTexts
                    else if theVerb is "colour" then
                        my giveColour(aFont, item -1 of theWords)
                    else if thePlace is "up" then
                        grow font aFont
                    else if thePlace is "down" then
                        shrink font aFont
                    else
                        set font size of aFont to thePlace as real
                    end if
                    return "Changed"
                end if
            end tell
            error "Word can't do “" & theVerb & "”"
        end doOrder

        on giveColour(aFont, aName)
            tell application "Microsoft Word"
                if aName is "orange" then
                    set color of aFont to {230, 120, 0}
                    return
                end if
                set anIndex to black
                if aName is "red" then set anIndex to red
                if aName is "blue" then set anIndex to blue
                if aName is "green" then set anIndex to green
                if aName is "yellow" then set anIndex to dark yellow
                if aName is "purple" then set anIndex to violet
                if aName is "gray" then set anIndex to gray50
                if aName is "white" then set anIndex to white
                set color index of aFont to anIndex
            end tell
        end giveColour

        on addTable(aNumber, someRows)
            set columnCount to 1
            set theRows to {}
            repeat with aRow in someRows
                set theCells to my cellsOf(aRow as text)
                if (count of theCells) > columnCount then set columnCount to count of theCells
                set end of theRows to theCells
            end repeat
            tell application "Microsoft Word"
                -- One empty paragraph for the table, and one that stays under it.
                set aNew to my addAfter(aNumber, {"", ""}, style normal)
                set aTable to make new table at active document with properties {text object:my textRange(aNew), number of rows:(count of theRows), number of columns:columnCount}
                repeat with r from 1 to count of theRows
                    repeat with c from 1 to count of item r of theRows
                        if item c of item r of theRows is not "" then set content of text object of (get cell from table aTable row r column c) to item c of item r of theRows
                    end repeat
                end repeat
                try
                    set enable borders of border options of aTable to true
                end try
                try
                    set heading format of row 1 of aTable to true
                    set bold of font object of text object of row 1 of aTable to true
                end try
            end tell
            return "Table"
        end addTable

        """#

    private static let powerpoint = #"""
        on run argv
            tell application "Microsoft PowerPoint" to set isOpen to (count of presentations) > 0
            set theOrder to my withoutKeep(argv, isOpen)
            set theVerb to item 1 of theOrder
            set thePlace to ""
            if (count of theOrder) > 1 then set thePlace to item 2 of theOrder
            set theTexts to {}
            if (count of theOrder) > 2 then set theTexts to items 3 thru -1 of theOrder
            tell application "Microsoft PowerPoint"
                if theVerb is "new" or (count of presentations) is 0 then
                    if theVerb is not "new" and theVerb is not "read" and theVerb is not "slide" and theVerb is not "cover" then error "There is no presentation open"
                    if theVerb is not "read" then make new presentation
                    if theVerb is "new" then return ""
                end if
                if theVerb is "read" then return my readAll()
            end tell
            return my doOrder(theVerb, thePlace, theTexts)
        end run

        on currentSlide()
            tell application "Microsoft PowerPoint"
                if (count of slides of active presentation) is 0 then return 0
                try
                    return current show position of slideshow view of slide show window 1
                end try
                try
                    return slide index of slide of view of document window 1
                end try
                try
                    return slide index of slide 1 of slide range of selection of document window 1
                end try
            end tell
            return 1
        end currentSlide

        on slideNumber(aPlace, aTotal)
            if aPlace is "last" or aPlace is "end" then return aTotal
            if aPlace is "first" then return 1
            set nowAt to my currentSlide()
            if aPlace is "this" or aPlace is "" then return nowAt
            if aPlace is "next" then return nowAt + 1
            if aPlace is "previous" then return nowAt - 1
            return aPlace as integer
        end slideNumber

        on checked(aNumber, aTotal)
            if aNumber < 1 or aNumber > aTotal then error "There is no slide " & aNumber & "; there are " & aTotal
            return aNumber
        end checked

        on kindOf(aSlide, aShape)
            tell application "Microsoft PowerPoint"
                try
                    set aType to (placeholder type of aShape) as text
                    if aType contains "subtitle" then return "subtitle"
                    if aType contains "title" then return "title"
                    if aType contains "slide number" or aType contains "footer" or aType contains "date placeholder" or aType contains "header" then return "footer"
                end try
            end tell
            return "text"
        end kindOf

        on titleShape(aNumber)
            tell application "Microsoft PowerPoint"
                repeat with aShape in (get place holders of slide aNumber of active presentation)
                    if my kindOf(aNumber, aShape) is "title" then return contents of aShape
                end repeat
            end tell
            return missing value
        end titleShape

        on bodyShape(aNumber)
            tell application "Microsoft PowerPoint"
                repeat with aShape in (get place holders of slide aNumber of active presentation)
                    set aKind to my kindOf(aNumber, aShape)
                    if aKind is "text" or aKind is "subtitle" then
                        if has text frame of aShape then return contents of aShape
                    end if
                end repeat
            end tell
            return missing value
        end bodyShape

        on addBox(aNumber, aTop, aHeight)
            tell application "Microsoft PowerPoint"
                set aWidth to slide width of page setup of active presentation
                return make new text box at end of slide aNumber of active presentation with properties {left position:aWidth * 0.06, top:aTop, width:aWidth * 0.88, height:aHeight}
            end tell
        end addBox

        on writeTitle(aNumber, aText)
            set aShape to my titleShape(aNumber)
            if aShape is missing value then set aShape to my addBox(aNumber, 30, 60)
            tell application "Microsoft PowerPoint" to set content of text range of text frame of aShape to aText
        end writeTitle

        on writeBody(aNumber, someTexts, isAdding)
            set aShape to my bodyShape(aNumber)
            if aShape is missing value then set aShape to my addBox(aNumber, 120, 300)
            set aText to my joinTexts(someTexts, return)
            tell application "Microsoft PowerPoint"
                if isAdding then
                    set oldText to content of text range of text frame of aShape
                    if oldText is not "" and oldText is not missing value then set aText to oldText & return & aText
                end if
                set content of text range of text frame of aShape to aText
            end tell
        end writeBody

        on readAll()
            set theLines to {}
            tell application "Microsoft PowerPoint"
                if (count of presentations) is 0 then return "name" & theTab & "No presentation yet"
                set end of theLines to "name" & theTab & name of active presentation
                set aTotal to count of slides of active presentation
                set nowAt to my currentSlide()
                if aTotal > 0 then set end of theLines to "fact" & theTab & "Slide in front: " & nowAt & " of " & aTotal
                repeat with aNumber from 1 to aTotal
                    set end of theLines to "item" & theTab & aNumber & theTab & "slide" & theTab
                    if aNumber is nowAt then set end of theLines to "here" & theTab & aNumber
                    set aCount to count of shapes of slide aNumber of active presentation
                    if aCount > 25 then set aCount to 25
                    repeat with anIndex from 1 to aCount
                        set aShape to shape anIndex of slide aNumber of active presentation
                        try
                            if has table of aShape then
                                set end of theLines to "item" & theTab & aNumber & "." & anIndex & theTab & "table" & theTab & my tableText(aShape)
                            else if has text frame of aShape then
                                set aText to content of text range of text frame of aShape
                                if aText is missing value then set aText to ""
                                set aKind to my kindOf(aNumber, aShape)
                                if aKind is not "footer" and (aText is not "" or aKind is not "text") then set end of theLines to "item" & theTab & aNumber & "." & anIndex & theTab & aKind & theTab & my tidy(aText)
                            end if
                        end try
                    end repeat
                    try
                        set aNote to content of text range of text frame of place holder 2 of notes page of slide aNumber of active presentation
                        if aNote is not "" and aNote is not missing value then set end of theLines to "item" & theTab & aNumber & ".n" & theTab & "notes" & theTab & my tidy(aNote)
                    end try
                end repeat
            end tell
            return my joinTexts(theLines, linefeed)
        end readAll

        on tableText(aShape)
            set theRows to {}
            tell application "Microsoft PowerPoint"
                set aTable to table object of aShape
                set rowCount to count of rows of aTable
                set columnCount to count of columns of aTable
                if rowCount > 12 then set rowCount to 12
                repeat with r from 1 to rowCount
                    set theCells to {}
                    repeat with c from 1 to columnCount
                        set end of theCells to my tidy(content of text range of text frame of shape of (get cell from aTable row r column c))
                    end repeat
                    set end of theRows to my joinTexts(theCells, " | ")
                end repeat
            end tell
            return my joinTexts(theRows, " / ")
        end tableText

        on hexColour(aName)
            if aName is "red" then return {192, 0, 0}
            if aName is "blue" then return {0, 90, 190}
            if aName is "green" then return {0, 130, 60}
            if aName is "orange" then return {230, 120, 0}
            if aName is "yellow" then return {240, 190, 0}
            if aName is "purple" then return {110, 50, 160}
            if aName is "gray" then return {118, 118, 118}
            if aName is "white" then return {255, 255, 255}
            return {0, 0, 0}
        end hexColour

        on doOrder(theVerb, thePlace, theTexts)
            tell application "Microsoft PowerPoint"
                set aTotal to count of slides of active presentation

                if theVerb is "slide" or theVerb is "cover" then
                    set afterSlide to aTotal
                    if thePlace is not "end" then set afterSlide to my slideNumber(thePlace, aTotal)
                    if afterSlide > aTotal then set afterSlide to aTotal
                    if afterSlide < 0 then set afterSlide to 0
                    set aLayout to slide layout text slide
                    if theVerb is "cover" then set aLayout to slide layout title slide
                    if afterSlide is aTotal then
                        make new slide at end of active presentation with properties {layout:aLayout}
                    else if afterSlide is 0 then
                        make new slide at beginning of active presentation with properties {layout:aLayout}
                    else
                        make new slide at after slide afterSlide of active presentation with properties {layout:aLayout}
                    end if
                    set aNumber to afterSlide + 1
                    if (count of theTexts) > 0 and item 1 of theTexts is not "" then my writeTitle(aNumber, item 1 of theTexts)
                    if (count of theTexts) > 1 then my writeBody(aNumber, items 2 thru -1 of theTexts, false)
                    try
                        go to slide view of document window 1 number aNumber
                    end try
                    return "Slide " & aNumber
                end if

                if theVerb is "count" then return aTotal as text
                -- Only the presentation of Nib's own test, which was never saved.
                if theVerb is "close" then
                    if name of active presentation is not thePlace then error "Another presentation is in front"
                    if path of active presentation is not in {"", missing value} then error "This presentation was saved before"
                    close active presentation saving no
                    return "Closed"
                end if
                if theVerb is "undo" then
                    undo active presentation times (thePlace as integer)
                    if (count of theTexts) is 0 then return "Undone"
                    -- One order can be several steps: on until everything is as it was.
                    set aGoal to my fileText(item 1 of theTexts)
                    set extraSteps to 0
                    repeat until my isSame(my contentsOnly(my readAll()), aGoal)
                        if extraSteps ≥ 30 then
                            redo active presentation times extraSteps
                            return "Partly"
                        end if
                        undo active presentation times 1
                        set extraSteps to extraSteps + 1
                    end repeat
                    return "Undone"
                end if
                if theVerb is "present" then
                    if thePlace is "stop" then
                        exit slide show slideshow view of slide show window 1
                        return "Stopped"
                    end if
                    set aSettings to slide show settings of active presentation
                    set aNumber to my checked(my slideNumber(thePlace, aTotal), aTotal)
                    set range type of aSettings to slide show range
                    set starting slide of aSettings to aNumber
                    set ending slide of aSettings to aTotal
                    run slide show aSettings
                    return "Started"
                end if
                if theVerb is "replace" then return my replaceAll(item 1 of theTexts, item 2 of theTexts)
                if theVerb is "align" or theVerb is "size" or theVerb is "font" or theVerb is "colour" then return my dressUp(theVerb, thePlace, theTexts)
                if aTotal is 0 then error "There are no slides yet"

                if theVerb is "move" then
                    set theWords to my splitText(thePlace, " ")
                    set aNumber to my checked(my slideNumber(item 1 of theWords, aTotal), aTotal)
                    set toWhere to item -1 of theWords
                    if toWhere is "end" then
                        set aGoal to aTotal
                    else if toWhere is "first" then
                        set aGoal to 1
                    else
                        set aGoal to toWhere as integer
                        if item 2 of theWords is "after" and aGoal < aNumber then set aGoal to aGoal + 1
                        if item 2 of theWords is "before" and aGoal > aNumber then set aGoal to aGoal - 1
                    end if
                    if aGoal > aTotal then set aGoal to aTotal
                    if aGoal < 1 then set aGoal to 1
                    if aGoal is aNumber then return "Slide " & aGoal
                    if aGoal is aTotal then
                        move slide aNumber of active presentation to end of active presentation
                    else if aGoal is 1 then
                        move slide aNumber of active presentation to beginning of active presentation
                    else if aGoal < aNumber then
                        move slide aNumber of active presentation to before slide aGoal of active presentation
                    else
                        move slide aNumber of active presentation to after slide aGoal of active presentation
                    end if
                    return "Slide " & aGoal
                end if

                if thePlace contains "." then
                    set theParts to my splitText(thePlace, ".")
                    set aNumber to my checked((item 1 of theParts) as integer, aTotal)
                    if item 2 of theParts is "n" then
                        set theVerb to "notes"
                    else
                        set aShape to shape ((item 2 of theParts) as integer) of slide aNumber of active presentation
                        if theVerb is "delete" then
                            delete aShape
                            return "Deleted"
                        end if
                        set content of text range of text frame of aShape to my joinTexts(my splitText(item 1 of theTexts, linefeed), return)
                        return "Slide " & aNumber
                    end if
                else
                    set aNumber to my checked(my slideNumber(thePlace, aTotal), aTotal)
                end if

                if theVerb is "go" then
                    try
                        go to slide view of document window 1 number aNumber
                    on error
                        repeat while (current show position of slideshow view of slide show window 1) < aNumber
                            go to next slide slideshow view of slide show window 1
                        end repeat
                    end try
                else if theVerb is "title" then
                    my writeTitle(aNumber, item 1 of theTexts)
                else if theVerb is "body" then
                    my writeBody(aNumber, theTexts, false)
                else if theVerb is "add" then
                    my writeBody(aNumber, theTexts, true)
                else if theVerb is "notes" then
                    set content of text range of text frame of place holder 2 of notes page of slide aNumber of active presentation to my joinTexts(theTexts, return)
                else if theVerb is "delete" then
                    delete slide aNumber of active presentation
                else if theVerb is "copy" then
                    try
                        duplicate slide aNumber of active presentation
                    on error
                        copy object slide aNumber of active presentation
                        go to slide view of document window 1 number aNumber
                        paste object view of document window 1
                    end try
                else if theVerb is "hide" then
                    set hidden of slide show transition of slide aNumber of active presentation to true
                else if theVerb is "table" then
                    my addTable(aNumber, theTexts)
                else
                    error "PowerPoint can't do “" & theVerb & "”"
                end if
                return "Slide " & aNumber
            end tell
        end doOrder

        on addTable(aNumber, someRows)
            set columnCount to 1
            set theRows to {}
            repeat with aRow in someRows
                set theCells to my cellsOf(aRow as text)
                if (count of theCells) > columnCount then set columnCount to count of theCells
                set end of theRows to theCells
            end repeat
            set aBody to my bodyShape(aNumber)
            tell application "Microsoft PowerPoint"
                set aWidth to slide width of page setup of active presentation
                set aTop to aWidth * 0.16
                set aLeft to aWidth * 0.06
                set tableWidth to aWidth * 0.88
                if aBody is not missing value then
                    set aTop to top of aBody
                    set aLeft to left position of aBody
                    set tableWidth to width of aBody
                    if content of text range of text frame of aBody is "" then delete aBody
                end if
                set aShape to make new shape table at slide aNumber of active presentation with properties {number of rows:(count of theRows), number of columns:columnCount, left position:aLeft, top:aTop, width:tableWidth, height:(count of theRows) * 30}
                set aTable to table object of aShape
                repeat with r from 1 to count of theRows
                    repeat with c from 1 to count of item r of theRows
                        set content of text range of text frame of shape of (get cell from aTable row r column c) to item c of item r of theRows
                    end repeat
                end repeat
            end tell
        end addTable

        on replaceAll(oldText, newText)
            set aCount to 0
            tell application "Microsoft PowerPoint"
                repeat with aNumber from 1 to count of slides of active presentation
                    repeat with anIndex from 1 to count of shapes of slide aNumber of active presentation
                        set aShape to shape anIndex of slide aNumber of active presentation
                        if has text frame of aShape then
                            set aRange to text range of text frame of aShape
                            set aText to content of aRange
                            if aText is not missing value and aText contains oldText then
                                set startAt to 1
                                repeat
                                    set aText to content of aRange
                                    if startAt > (count of aText) then exit repeat
                                    set anOffset to offset of oldText in (text startAt thru -1 of aText)
                                    if anOffset is 0 then exit repeat
                                    set fromHere to startAt + anOffset - 1
                                    set toHere to fromHere + (count of oldText) - 1
                                    set content of characters fromHere thru toHere of aRange to newText
                                    set aCount to aCount + 1
                                    set startAt to fromHere + (count of newText)
                                end repeat
                            end if
                        end if
                    end repeat
                end repeat
            end tell
            if aCount is 0 then error "“" & oldText & "” isn't in this presentation"
            return aCount as text
        end replaceAll

        on dressUp(theVerb, thePlace, theTexts)
            tell application "Microsoft PowerPoint"
                set aSelection to selection of document window 1
                set aType to (selection type of aSelection) as text
                if aType contains "none" or aType contains "slides" then error "Select the text or the shapes first"
                if theVerb is "align" then
                    if aType contains "text" then
                        set anAlignment to paragraph align left
                        if thePlace is "center" or thePlace is "middle" then set anAlignment to paragraph align center
                        if thePlace is "right" then set anAlignment to paragraph align right
                        set alignment of paragraph format of text range of aSelection to anAlignment
                        return "Aligned"
                    end if
                    set theShapes to shape range of aSelection
                    set isAlone to (count of shapes of theShapes) is 1
                    if thePlace is "spread horizontal" then
                        distribute theShapes distribute type distribute horizontally relative to slide false
                    else if thePlace is "spread vertical" then
                        distribute theShapes distribute type distribute vertically relative to slide false
                    else
                        set aHow to align lefts
                        if thePlace is "center" then set aHow to align centers
                        if thePlace is "right" then set aHow to align rights
                        if thePlace is "top" then set aHow to align tops
                        if thePlace is "bottom" then set aHow to align bottoms
                        if thePlace is "middle" then set aHow to align middles
                        align theShapes align type aHow relative to slide isAlone
                    end if
                    return "Aligned"
                end if
                set theRanges to {}
                if aType contains "text" then
                    set theRanges to {text range of aSelection}
                else
                    repeat with anIndex from 1 to count of shapes of shape range of aSelection
                        set aShape to shape anIndex of shape range of aSelection
                        if has text frame of aShape then set end of theRanges to text range of text frame of aShape
                    end repeat
                end if
                repeat with aRange in theRanges
                    set aFont to font of aRange
                    if theVerb is "font" then
                        set font name of aFont to item 1 of theTexts
                    else if theVerb is "colour" then
                        set font color of aFont to my hexColour(item -1 of my splitText(thePlace, " "))
                    else
                        if thePlace is "up" or thePlace is "down" then
                            set aSize to font size of aFont
                            if aSize < 1 then set aSize to 18
                            set aStep to 1.2
                            if thePlace is "down" then set aStep to 0.84
                            set font size of aFont to round (aSize * aStep)
                        else
                            set font size of aFont to thePlace as real
                        end if
                    end if
                end repeat
            end tell
            return "Changed"
        end dressUp

        """#

    private static let excel = #"""
        on run argv
            set theVerb to item 1 of argv
            set thePlace to ""
            if (count of argv) > 1 then set thePlace to item 2 of argv
            set theTexts to {}
            if (count of argv) > 2 then set theTexts to items 3 thru -1 of argv
            tell application "Microsoft Excel"
                if theVerb is "new" or (count of workbooks) is 0 then
                    if theVerb is "read" then return "name" & theTab & "No workbook yet"
                    if theVerb is not "new" and theVerb is not "cell" and theVerb is not "rows" then error "There is no workbook open"
                    make new workbook
                    if theVerb is "new" then return ""
                end if
                if theVerb is "read" then return my readAll()
                if theVerb is "snapshot" then return my snapshot()
                if theVerb is "restore" then return my restore(thePlace)
            end tell
            return my doOrder(theVerb, thePlace, theTexts)
        end run

        -- Excel can't undo what another program did, so Nib remembers the cells itself.
        on snapshot()
            tell application "Microsoft Excel"
                set aUsed to used range of active sheet
                set rowCount to count of rows of aUsed
                set columnCount to count of columns of aUsed
                if rowCount * columnCount > 60000 then return ""
                set theFormulas to my listOf(formula of aUsed, rowCount, columnCount)
                set theValues to my listOf(value of aUsed, rowCount, columnCount)
                set theRows to {}
                repeat with r from 1 to rowCount
                    set rowFormulas to item r of theFormulas
                    set rowValues to item r of theValues
                    -- A telephone number kept as text has to stay text: 0612…
                    repeat with c from 1 to columnCount
                        if class of item c of rowValues is text then
                            set aText to (item c of rowFormulas) as text
                            if aText is not "" and "0123456789+-.,(" contains character 1 of aText then set item c of rowFormulas to "'" & aText
                        end if
                    end repeat
                    set end of theRows to my joinTexts(rowFormulas, character id 31)
                end repeat
                set chartCount to 0
                try
                    set chartCount to count of chart objects of active sheet
                end try
                return my joinTexts({name of active workbook, name of active sheet, my addressOf(aUsed), my joinTexts(theRows, character id 30), chartCount as text}, character id 29)
            end tell
        end snapshot

        on restore(aPath)
            set theParts to my splitText(read (POSIX file aPath) as «class utf8», character id 29)
            set theRows to {}
            repeat with aRow in my splitText(item 4 of theParts, character id 30)
                set end of theRows to my splitText(aRow as text, character id 31)
            end repeat
            tell application "Microsoft Excel"
                set aSheet to worksheet (item 2 of theParts) of workbook (item 1 of theParts)
                activate object aSheet
                clear contents used range of aSheet
                if (count of theRows) is 1 and (count of item 1 of theRows) is 1 then
                    set formula of range (item 3 of theParts) of aSheet to item 1 of item 1 of theRows
                else
                    set formula of range (item 3 of theParts) of aSheet to theRows
                end if
                -- The charts that came after.
                try
                    repeat with anIndex from (count of chart objects of aSheet) to ((item 5 of theParts) as integer) + 1 by -1
                        delete chart object anIndex of aSheet
                    end repeat
                end try
            end tell
            return "Restored"
        end restore

        on theRange(aPlace)
            tell application "Microsoft Excel"
                if aPlace is "" or aPlace is "selection" then return selection
                set aSheet to active sheet
                if aPlace contains "!" then
                    set theParts to my splitText(aPlace, "!")
                    set aName to item 1 of theParts
                    if aName starts with "'" then set aName to text 2 thru -2 of aName
                    set aSheet to worksheet aName of active workbook
                    set aPlace to item 2 of theParts
                end if
                return range aPlace of aSheet
            end tell
        end theRange

        on addressOf(aRange)
            tell application "Microsoft Excel" to return get address aRange without row absolute and column absolute
        end addressOf

        -- The columns that are in use, and not all million rows of them.
        on usedPart(aRange)
            tell application "Microsoft Excel"
                set aUsed to used range of active sheet
                set lastRow to (first row index of aUsed) + (count of rows of aUsed) - 1
                set firstRow to first row index of aRange
                set rowCount to count of rows of aRange
                if rowCount > 100000 then
                    set firstRow to first row index of aUsed
                    set rowCount to count of rows of aUsed
                end if
                set firstColumn to first column index of aRange
                return get resize (cell firstRow of column firstColumn of active sheet) row size rowCount column size (count of columns of aRange)
            end tell
        end usedPart

        on columnLetter(aNumber)
            set aName to ""
            set aRest to aNumber
            repeat while aRest > 0
                set aPiece to (aRest - 1) mod 26
                set aName to (character id (65 + aPiece)) & aName
                set aRest to (aRest - 1 - aPiece) div 26
            end repeat
            return aName
        end columnLetter

        -- The first row of the table with its column, by its heading.
        on columnNamed(aName)
            tell application "Microsoft Excel"
                set aUsed to used range of active sheet
                set firstColumn to first column index of aUsed
                set columnCount to count of columns of aUsed
                set rowCount to count of rows of aUsed
                if rowCount > 10 then set rowCount to 10
                if columnCount > 60 then set columnCount to 60
                repeat with isLoose in {false, true}
                    repeat with r from 1 to rowCount
                        repeat with c from 1 to columnCount
                            set aText to (string value of cell c of row r of aUsed) as text
                            if aText is aName or ((isLoose as boolean) and aText is not "" and (aText contains aName or (aName contains aText and (count of aText) > 3))) then return {my columnLetter(firstColumn + c - 1), (first row index of aUsed) + r - 1}
                        end repeat
                    end repeat
                end repeat
            end tell
            error "There is no column called “" & aName & "”"
        end columnNamed

        on numberText(aValue)
            if class of aValue is date then
                set aMonth to (month of aValue) as integer
                set aDay to day of aValue
                set aLine to (year of aValue as text) & "-" & (text -2 thru -1 of ("0" & aMonth)) & "-" & (text -2 thru -1 of ("0" & aDay))
                if time of aValue is not 0 then set aLine to aLine & " " & (text -2 thru -1 of ("0" & (hours of aValue))) & ":" & (text -2 thru -1 of ("0" & (minutes of aValue)))
                return aLine
            end if
            if aValue is missing value then return ""
            -- 12000 and not 1.2E+4.
            if class of aValue is real then
                if aValue mod 1 is 0 and aValue < 500000000 and aValue > -500000000 then return (aValue as integer) as text
            end if
            return my tidy(aValue as text)
        end numberText

        -- Excel gives numbers when asked, but no text and no cell, as INDEX does.
        on outcome(aFormula)
            set aBody to text 2 thru -1 of aFormula
            tell application "Microsoft Excel"
                try
                    set aValue to evaluate name aFormula
                    if class of aValue is in {real, integer, date, boolean, text} then return my numberText(aValue)
                end try
                try
                    set isWrong to (evaluate name ("=ISERROR(" & aBody & ")")) as boolean
                on error
                    set isWrong to true
                end try
                if isWrong then error "Excel can't work out " & aFormula
                if (evaluate name ("=ISNUMBER(" & aBody & ")")) as boolean then return my numberText(evaluate name ("=(" & aBody & ")+0"))
                set aCount to (evaluate name ("=LEN(" & aBody & ")")) as integer
                if aCount > 150 then set aCount to 150
                set theNumbers to {}
                repeat with anIndex from 1 to aCount
                    set end of theNumbers to (evaluate name ("=UNICODE(MID(" & aBody & "," & anIndex & ",1))")) as integer
                end repeat
            end tell
            if theNumbers is {} then return ""
            -- Not between "tell" and "end tell": a character is something else to Excel.
            return my tidy(character id theNumbers)
        end outcome

        on listOf(aThing, rowCount, columnCount)
            if rowCount is 1 and columnCount is 1 then return {{aThing}}
            return aThing
        end listOf

        on readAll()
            set theLines to {}
            tell application "Microsoft Excel"
                set end of theLines to "name" & theTab & name of active workbook
                set theSheets to {}
                repeat with aSheet in (get worksheets of active workbook)
                    set end of theSheets to name of aSheet
                end repeat
                set end of theLines to "fact" & theTab & "Sheet in front: " & (name of active sheet) & ". All sheets: " & my joinTexts(theSheets, ", ")
                set aUsed to used range of active sheet
                set firstRow to first row index of aUsed
                set firstColumn to first column index of aUsed
                set rowCount to count of rows of aUsed
                set columnCount to count of columns of aUsed
                try
                    set end of theLines to "fact" & theTab & "Selected: " & my addressOf(selection)
                end try
                if rowCount is 1 and columnCount is 1 and ((string value of aUsed) as text) is "" then return my joinTexts(theLines, linefeed)
                set end of theLines to "fact" & theTab & "In use: " & my addressOf(aUsed) & ". Columns " & my columnLetter(firstColumn) & " to " & my columnLetter(firstColumn + columnCount - 1)
                if columnCount > 30 then set columnCount to 30
                set shownCount to rowCount
                if shownCount > 150 then
                    set shownCount to 150
                    set end of theLines to "fact" & theTab & "Only the first 150 of " & rowCount & " rows are shown; formulas and calc see all of them."
                end if
                set aPiece to get resize aUsed row size shownCount column size columnCount
                set theValues to my listOf(value of aPiece, shownCount, columnCount)
                set theFormulas to my listOf(formula of aPiece, shownCount, columnCount)
                repeat with r from 1 to shownCount
                    set theCells to {}
                    set rowValues to item r of theValues
                    set rowFormulas to item r of theFormulas
                    repeat with c from 1 to columnCount
                        set aText to my numberText(item c of rowValues)
                        set aFormula to (item c of rowFormulas) as text
                        if aFormula starts with "=" then set aText to aText & " (" & aFormula & ")"
                        set end of theCells to aText
                    end repeat
                    set end of theLines to "item" & theTab & (firstRow + r - 1) & theTab & theTab & my joinTexts(theCells, theTab)
                end repeat
            end tell
            return my joinTexts(theLines, linefeed)
        end readAll

        -- Excel's own way ends in an alert that waits for a click.
        on swapText(oldText, newText)
            set aTotal to 0
            tell application "Microsoft Excel"
                set aUsed to used range of active sheet
                set rowCount to count of rows of aUsed
                set columnCount to count of columns of aUsed
                if rowCount * columnCount > 60000 then error "This sheet is too large for that. Use Edit → Find → Replace"
                set theFormulas to my listOf(formula of aUsed, rowCount, columnCount)
                set theValues to my listOf(value of aUsed, rowCount, columnCount)
                repeat with r from 1 to rowCount
                    set rowFormulas to item r of theFormulas
                    repeat with c from 1 to columnCount
                        set aText to (item c of rowFormulas) as text
                        if aText contains oldText then
                            set aChange to my joinTexts(my splitText(aText, oldText), newText)
                            if aChange is not aText then
                                if class of item c of item r of theValues is text and aChange is not "" and "0123456789+-.,(" contains character 1 of aChange then set aChange to "'" & aChange
                                set formula of cell c of row r of aUsed to aChange
                                set aTotal to aTotal + 1
                            end if
                        end if
                    end repeat
                end repeat
            end tell
            if aTotal is 0 then error "“" & oldText & "” isn't on this sheet"
            return aTotal as text
        end swapText

        on tableRange()
            tell application "Microsoft Excel"
                set aRegion to current region of selection
                if (count of rows of aRegion) > 1 then return aRegion
                return used range of active sheet
            end tell
        end tableRange

        on tint(aName)
            if aName is "green" then return {198, 239, 206}
            if aName is "red" then return {255, 199, 206}
            if aName is "orange" then return {255, 217, 170}
            if aName is "blue" then return {200, 222, 250}
            return {255, 235, 156}
        end tint

        on doOrder(theVerb, thePlace, theTexts)
            set theWords to my splitText(thePlace, " ")
            tell application "Microsoft Excel"
                if theVerb is "cell" then
                    set formula of my theRange(thePlace) to item 1 of theTexts
                    return thePlace
                end if
                if theVerb is "fill" and thePlace is not "down" then
                    set aRange to my theRange(thePlace)
                    if (count of rows of aRange) > 100000 then set aRange to my usedPart(aRange)
                    set formula of aRange to item 1 of theTexts
                    return thePlace
                end if
                if theVerb is "fill" then
                    set aRange to selection
                    if (count of rows of aRange) is 1 then
                        set firstColumn to first column index of aRange
                        set firstRow to first row index of aRange
                        set lastRow to 0
                        repeat with aStep in {-1, count of columns of aRange}
                            if lastRow is 0 and (firstColumn > 1 or aStep > 0) then
                                set anEdge to get offset (cell 1 of aRange) column offset (aStep as integer)
                                if ((string value of anEdge) as text) is not "" and ((string value of (get offset anEdge row offset 1)) as text) is not "" then set lastRow to first row index of (get end anEdge direction toward the bottom)
                            end if
                        end repeat
                        -- Nothing next to it: as far down as the sheet goes.
                        if lastRow is 0 then
                            set aUsed to used range of active sheet
                            set lastRow to (first row index of aUsed) + (count of rows of aUsed) - 1
                        end if
                        if lastRow ≤ firstRow then error "Nib can't see how far down it should go. Select the cells it is for"
                        set aRange to get resize aRange row size (lastRow - firstRow + 1)
                    end if
                    fill down aRange
                    return my addressOf(aRange)
                end if
                if theVerb is "rows" then
                    set theRows to {}
                    set columnCount to 1
                    repeat with aRow in theTexts
                        set theCells to my cellsOf(aRow as text)
                        if (count of theCells) > columnCount then set columnCount to count of theCells
                        set end of theRows to theCells
                    end repeat
                    set aStart to my theRange(thePlace)
                    repeat with r from 1 to count of theRows
                        repeat with c from 1 to count of item r of theRows
                            set formula of (get offset aStart row offset (r - 1) column offset (c - 1)) to item c of item r of theRows
                        end repeat
                    end repeat
                    return my addressOf(get resize aStart row size (count of theRows) column size columnCount)
                end if
                if theVerb is "calc" then return my outcome(item 1 of theTexts)
                if theVerb is "total" or theVerb is "count" then return my summed(theVerb, theWords, theTexts)
                if theVerb is "go" then
                    select my theRange(thePlace)
                    return thePlace
                end if
                if theVerb is "undo" then
                    repeat (thePlace as integer) times
                        undo
                    end repeat
                    return "Undone"
                end if
                if theVerb is "sort" or theVerb is "filter" then
                    if thePlace is "off" then
                        try
                            show all data active sheet
                        end try
                        set autofilter mode of active sheet to false
                        return "Filter off"
                    end if
                    set aTable to my tableRange()
                    set headerRow to first row index of aTable
                    set aColumn to item 1 of theWords
                    if aColumn is "?" then
                        set aFound to my columnNamed(item -1 of theTexts)
                        set aColumn to item 1 of aFound
                        set headerRow to item 2 of aFound
                        set aTable to current region of range (aColumn & headerRow) of active sheet
                    else if aColumn is "selection" then
                        set aColumn to my columnLetter(first column index of selection)
                    end if
                    set columnIndex to first column index of range (aColumn & "1") of active sheet
                    if columnIndex < first column index of aTable or columnIndex > (first column index of aTable) + (count of columns of aTable) - 1 then
                        -- Another table than the one with the selection.
                        set aSpot to range (aColumn & "1") of active sheet
                        if ((string value of aSpot) as text) is "" then set aSpot to get end aSpot direction toward the bottom
                        set aTable to current region of aSpot
                        set headerRow to first row index of aTable
                    end if
                    set lastRow to (first row index of aTable) + (count of rows of aTable) - 1
                    -- A total under the table stays there.
                    if theVerb is "sort" and lastRow > headerRow + 2 then
                        set aLook to (formula of range (aColumn & lastRow) of active sheet) as text
                        set aLabel to (string value of cell 1 of row (count of rows of aTable) of aTable) as text
                        if (aLook contains "SUM(" or aLook contains "SUBTOTAL(" or aLook contains "AVERAGE(") and ((formula of range (aColumn & (lastRow - 1)) of active sheet) as text) does not contain "(" then set aLabel to "Total"
                        if aLabel starts with "Tota" then set lastRow to lastRow - 1
                    end if
                    set aTable to range (my columnLetter(first column index of aTable) & headerRow & ":" & my columnLetter((first column index of aTable) + (count of columns of aTable) - 1) & lastRow) of active sheet
                    if columnIndex < first column index of aTable or columnIndex > (first column index of aTable) + (count of columns of aTable) - 1 then error "Column " & aColumn & " isn't in the table"
                    if theVerb is "sort" then
                        set anOrder to sort ascending
                        if item -1 of theWords is "down" then set anOrder to sort descending
                        sort aTable key1 (range (aColumn & headerRow) of active sheet) order1 anOrder header header yes
                    else
                        autofilter range aTable field (columnIndex - (first column index of aTable) + 1) criteria1 (item 1 of theTexts)
                    end if
                    return "Column " & aColumn
                end if
                if theVerb is "chart" then return my addChart(theWords, theTexts)
                if theVerb is "insert" or theVerb is "delete" then
                    if item 1 of theWords is "row" then
                        set aNumber to item 2 of theWords
                        if aNumber is "selection" then set aNumber to (first row index of selection) as text
                        if aNumber is "below" then set aNumber to ((first row index of selection) + 1) as text
                        set aRange to range (aNumber & ":" & aNumber) of active sheet
                        if theVerb is "insert" then
                            insert into range aRange shift shift down
                        else
                            delete range aRange shift shift up
                        end if
                        return "Row " & aNumber
                    end if
                    if item 1 of theWords is "column" then
                        set aLetter to item 2 of theWords
                        if aLetter is "?" then set aLetter to item 1 of my columnNamed(item 1 of theTexts)
                        if aLetter is "selection" then set aLetter to my columnLetter(first column index of selection)
                        set aRange to range (aLetter & ":" & aLetter) of active sheet
                        if theVerb is "insert" then
                            insert into range aRange shift shift to right
                        else
                            delete range aRange shift shift to left
                        end if
                        return "Column " & aLetter
                    end if
                    clear contents my theRange(thePlace)
                    return thePlace
                end if
                if theVerb is "sheet" then
                    set aName to ""
                    if (count of theTexts) > 0 then set aName to item 1 of theTexts
                    if thePlace is "name" then
                        set name of active sheet to aName
                        return aName
                    end if
                    if thePlace is "" then
                        repeat with aSheet in (get worksheets of active workbook)
                            if (name of aSheet) is aName or (name of aSheet) contains aName then
                                activate object (worksheet (name of aSheet) of active workbook)
                                return name of active sheet
                            end if
                        end repeat
                    end if
                    make new worksheet at end of active workbook
                    activate object (worksheet (count of worksheets of active workbook) of active workbook)
                    if aName is not "" then set name of active sheet to aName
                    return name of active sheet
                end if
                if theVerb is "format" then
                    set aRange to my askedRange(thePlace, theWords, theTexts)
                    set aLook to item -1 of theWords
                    if aLook is "euro" then set number format of aRange to "€ #,##0.00"
                    if aLook is "percent" then set number format of aRange to "0.0%"
                    if aLook is "number" then set number format of aRange to "#,##0.00"
                    if aLook is "whole" then set number format of aRange to "#,##0"
                    if aLook is "date" then set number format of aRange to "dd-mm-yyyy"
                    if aLook is "text" then set number format of aRange to "@"
                    if aLook is "plain" then set number format of aRange to "General"
                    if aLook is "bold" or aLook is "header" then set bold of font object of aRange to true
                    if aLook is "header" then set color of interior object of aRange to {221, 235, 247}
                    return my addressOf(aRange)
                end if
                if theVerb is "mark" then
                    set aRange to my askedRange(thePlace, theWords, theTexts)
                    set aColour to my tint(item -1 of theWords)
                    set aTest to item 1 of theTexts
                    if aTest is "all" then
                        set color of interior object of aRange to aColour
                        return "Coloured"
                    end if
                    set aSign to operator equal
                    set aValue to aTest
                    if aTest starts with ">=" then
                        set aSign to operator greater equal
                        set aValue to text 3 thru -1 of aTest
                    else if aTest starts with "<=" then
                        set aSign to operator less equal
                        set aValue to text 3 thru -1 of aTest
                    else if aTest starts with "<>" then
                        set aSign to operator not equal
                        set aValue to text 3 thru -1 of aTest
                    else if aTest starts with ">" then
                        set aSign to operator greater
                        set aValue to text 2 thru -1 of aTest
                    else if aTest starts with "<" then
                        set aSign to operator less
                        set aValue to text 2 thru -1 of aTest
                    else if aTest starts with "=" then
                        set aValue to text 2 thru -1 of aTest
                    end if
                    try
                        aValue as real
                    on error
                        if aValue does not start with "\"" then set aValue to "=\"" & aValue & "\""
                    end try
                    set aRule to make new format condition at aRange with properties {format condition type:cell value, condition operator:aSign, formula 1:aValue}
                    set color of interior object of aRule to aColour
                    return my addressOf(aRange)
                end if
                if theVerb is "freeze" then
                    set freeze panes of active window to false
                    set scroll row of active window to 1
                    set scroll column of active window to 1
                    if thePlace is "row" then
                        set split row of active window to 1
                        set split column of active window to 0
                    else
                        set split row of active window to 0
                        set split column of active window to 1
                    end if
                    set freeze panes of active window to true
                    return "Fixed"
                end if
                if theVerb is "width" then
                    autofit (entire column of used range of active sheet)
                    return "Fitted"
                end if
                if theVerb is "table" then
                    set aRange to my tableRange()
                    if (count of rows of selection) > 1 then set aRange to selection
                    make new list object at active sheet with properties {range object:aRange, show headers:true}
                    return my addressOf(aRange)
                end if
                if theVerb is "replace" then
                    return my swapText(item 1 of theTexts, item 2 of theTexts)
                end if
            end tell
            error "Excel can't do “" & theVerb & "”"
        end doOrder

        -- "B2:B9 euro", or "? euro" with a heading as the last text.
        on askedRange(thePlace, theWords, theTexts)
            set aSpot to item 1 of theWords
            if aSpot is "?" then
                set aFound to my columnNamed(item -1 of theTexts)
                tell application "Microsoft Excel"
                    set aUsed to used range of active sheet
                    set lastRow to (first row index of aUsed) + (count of rows of aUsed) - 1
                    return range ((item 1 of aFound) & ((item 2 of aFound) + 1) & ":" & (item 1 of aFound) & lastRow) of active sheet
                end tell
            end if
            return my theRange(aSpot)
        end askedRange

        on summed(theVerb, theWords, theTexts)
            set aSpot to item 1 of theWords
            set aKind to item 2 of theWords
            tell application "Microsoft Excel"
                if aSpot is "above" then
                    set aTarget to range (item 3 of theWords) of active sheet
                    set aRange to get offset aTarget row offset -1
                    if ((string value of aRange) as text) is "" then error "There is nothing above " & item 3 of theWords
                    if (first row index of aRange) > 1 and ((string value of (get offset aRange row offset -1)) as text) is not "" then
                        set aTop to get end aRange direction toward the top
                        set aRange to range (my addressOf(aTop) & ":" & my addressOf(aRange)) of active sheet
                    end if
                else if aSpot is "selection" then
                    set aRange to selection
                    if (count of rows of aRange) is 1 and (count of columns of aRange) is 1 then
                        if ((string value of aRange) as text) is "" then return my summed(theVerb, {"above", aKind, my addressOf(aRange)}, theTexts)
                        set aRange to my usedPart(entire column of aRange)
                    end if
                else
                    set aRange to my askedRange(aSpot, theWords, theTexts)
                    if (count of rows of aRange) > 100000 then set aRange to my usedPart(aRange)
                end if
                set anAddress to my addressOf(aRange)
                if theVerb is "count" then return my numberText(evaluate name ("=" & aKind & "(" & anAddress & ")"))
                if (count of theWords) > 2 then
                    set aTarget to range (item 3 of theWords) of active sheet
                else
                    set aTarget to get offset (cell 1 of aRange) row offset (count of rows of aRange)
                    -- An empty cell under the numbers may be part of the range already.
                    repeat while (first row index of aTarget) > 2 and ((string value of (get offset aTarget row offset -1)) as text) is ""
                        set aTarget to get offset aTarget row offset -1
                    end repeat
                    set lastRow to (first row index of aTarget) - 1
                    set aLetter to my columnLetter(first column index of aRange)
                    set anAddress to aLetter & (first row index of aRange) & ":" & aLetter & lastRow
                end if
                set formula of aTarget to "=" & aKind & "(" & anAddress & ")"
                return my addressOf(aTarget) & ": " & my numberText(value of aTarget)
            end tell
        end summed

        on addChart(theWords, theTexts)
            tell application "Microsoft Excel"
                if item 2 of theWords is "selection" then
                    set aRange to selection
                    if (count of rows of aRange) is 1 then set aRange to my tableRange()
                else
                    set aRange to my theRange(item 2 of theWords)
                end if
                set aUsed to used range of active sheet
                set aLeft to (left position of aUsed) + (width of aUsed) + 30
                set aTop to top of aRange
                -- Under the ones that are there already.
                try
                    repeat with anIndex from 1 to count of chart objects of active sheet
                        set aSpot to (top of chart object anIndex of active sheet) + (height of chart object anIndex of active sheet) + 15
                        if aSpot > aTop then set aTop to aSpot
                    end repeat
                end try
                set anObject to make new chart object at active sheet with properties {left position:aLeft, top:aTop, width:480, height:290}
                set aChart to chart of anObject
                set source data aChart source aRange
                set aKind to item 1 of theWords
                if aKind is "column" then set chart type of aChart to column clustered
                if aKind is "bar" then set chart type of aChart to bar clustered
                if aKind is "line" then set chart type of aChart to line markers
                if aKind is "pie" then set chart type of aChart to pie chart
                if (count of theTexts) > 0 then
                    set has title of aChart to true
                    set chart title text of chart title of aChart to item 1 of theTexts
                end if
            end tell
            return "Chart"
        end addChart

        """#
}
