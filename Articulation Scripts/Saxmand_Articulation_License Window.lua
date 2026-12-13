-- @noindex

local is_new_value, filename, sectionID, cmdID, mode, resolution, val, contextstr = reaper.get_action_context()

seperator = package.config:sub(1,1)  -- path separator: '/' on Unix, '\\' on Windows
scriptPath = debug.getinfo(1, 'S').source:match("@(.*[/\\])")
scriptPathSubfolder = scriptPath .. "Functions" .. seperator  

local functionsFilePath = ""
local functionsFileExtension = ""
local devMode = scriptPath:match("jesperankarfeldt") ~= nil
if devMode then
    local devFilesPath = reaper.GetResourcePath() .. "/Scripts/Saxmand-ReaPack-Private/Articulation Scripts/Functions/"
    package.path = package.path .. ";" .. devFilesPath .. "?.lua"
else
    package.path = package.path .. ";" .. scriptPathSubfolder .. "?.dat"
end
package.path = package.path .. ";" .. scriptPathSubfolder .. "?.lua"
package.path = package.path .. ";" .. scriptPathSubfolder .. "Helpers" .. seperator  .. "?.lua"

local license = require("check_license")
local ctx = reaper.ImGui_CreateContext('Articulation Script - License')

local registeredEmail, registeredCode = license.registered_license()
local isDemo_check = license.is_demo(registeredEmail)
local isDemoValid = license.is_demo_valid(registeredEmail)
--local isFree = license.check_articulation_script_list()
-- UI state
local email_buf = registeredEmail and registeredEmail or ''
local code_buf  = registeredCode and registeredCode or ''
local status_msg = (registeredEmail and registeredCode) and 'Active license installed' or ('Activation requires an active internet connection')
local validLicense = (registeredEmail and registeredCode)

local isDemo = isDemo_check and isDemoValid or false
if isDemo then 
    demo_end = email_buf
    email_buf = ""
    code_buf = ""
    validLicense = false
    status_msg = "Demo mode"
end
-- Function to set the toolbar icon state
local function setToolbarState(isActive)
    -- Set the command state to 1 for active, 0 for inactive
    reaper.SetToggleCommandState(0, cmdID, isActive and 1 or 0)
    reaper.RefreshToolbar(0) -- Refresh the toolbar to update the icon
end

local function exit()
    setToolbarState(false)
end


-- URLs
local BUY_URL     = "https://www.paypal.com/paypalme/saxmand"
local BUY_URL2     = "https://saxmaniac28.gumroad.com/coffee"
local SUPPORT_URL = "https://forum.cockos.com/showthread.php?t=299999"

-- Shared, so Windows gets a hidden console rather than one flashing over REAPER, and so
-- macOS is recognised at all: this used to test GetOS() for "mac", which an Intel Mac
-- reporting "OSX64" does not contain, so Buy and Support silently fell through to
-- xdg-open and did nothing.
local openWebpage = require("file_handling").openExternally

local text = 
[[Hi there. Thanks for your interest in my "Articulation Scripts" system.

These scripts are the result of 2 years work, and over 15 years of thinking and experience.
Therefor I ask for a donation of a minimum of $60, which works as a perpetual license. 
(You can use the scripts for free if you have 6 or less articulation scripts)

On the Paypal page please SUBMIT YOUR EMAIL and you will receive an activation code 
for that email, on that email, within 24 hours! 
The license is personal. You'll need internet connection when registrating in the app.

Paypal charges 2.9% + $0.30 per donation. 
After that I'll give 10% of all sales to ReaImGui and ReaPack development. 
Nothing could be done without the work of those who paved the way <3

I will continue developing the functionality of Articulation scripts, 
and will love any feedback and wishes for them.

This system were made for professionals composers, who see the value in it!! 
You could probably create some simple articulations scripts with a AI chatbot. 
If that feels better to you, then I encurage you to do that :) 

Best regards, Jesper
]]  


------------------------------------------------------------
-- UI loop
------------------------------------------------------------
local function loop()
    
    reaper.ImGui_SetNextWindowSize(ctx, 600, 456, reaper.ImGui_Cond_Appearing())
    
    local visible, open = reaper.ImGui_Begin(ctx, 'Articulation scripts - License window', true, 
    reaper.ImGui_WindowFlags_AlwaysAutoResize() | reaper.ImGui_WindowFlags_TopMost() | reaper.ImGui_WindowFlags_NoCollapse())
    if visible then
                
        local isEscape = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape())

        if isDemo then 
            reaper.ImGui_Text(ctx, "This is a free version of the scripts which will work until " .. (#demo_end == 22 and demo_end:gsub("DEMO_UNTIL_","") or "2026-05-05"))
            --reaper.ImGui_BeginDisabled(ctx) 
        end
        
        reaper.ImGui_TextColored(ctx, 0x999999FF, text)
        --reaper.ImGui_Text(ctx, 'Enter your license information:')
        reaper.ImGui_Separator(ctx)

        --if isDemo then reaper.ImGui_EndDisabled(ctx) end

        retval, email_buf = reaper.ImGui_InputText(ctx, 'Email', email_buf, reaper.ImGui_InputTextFlags_CharsNoBlank())

        retval, code_buf = reaper.ImGui_InputText(ctx, 'License Code', code_buf)
        
        if status_msg ~= '' then
            reaper.ImGui_TextColored(ctx, 0x999999FF, status_msg)
        end
        
        reaper.ImGui_Spacing(ctx)

        local disable = not devMode and validLicense
        
        if disable then reaper.ImGui_BeginDisabled(ctx) end
            if reaper.ImGui_Button(ctx, 'Activate', 120, 0) then
                if license.verify_code(email_buf, code_buf) then
                    if license.save_license(email_buf, code_buf) then
                        status_msg = 'License activated successfully.'
                        visible = false
                        validLicense = true
                    else
                        status_msg = 'No internet. Please check your connection.'    
                    end
                else
                    status_msg = 'Invalid license. Please check your details.'
                end
            end
        if disable then reaper.ImGui_EndDisabled(ctx) end

        --reaper.ImGui_SameLine(ctx)
        
        


        reaper.ImGui_SameLine(ctx)
        
        if reaper.ImGui_Button(ctx, 'Website', 60, 0) then
            openWebpage(SUPPORT_URL)
        end
        
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_Button(ctx, 'Close', 60, 0) or isEscape then
            open = false
        end
        
        --if devMode then 
            reaper.ImGui_SameLine(ctx)
            if reaper.ImGui_Button(ctx, 'Remove license') then
                reaper.SetExtState("ArticualtionScripts", "LicenseCode", "reset", false)
                reaper.SetExtState("ArticualtionScripts", "LicenseEmail", "reset", false)
            end
        --end
        

        if reaper.ImGui_Button(ctx, (validLicense) and 'Support development (Paypal)' or 'Buy License through Paypal') then
            openWebpage(BUY_URL)
            --reaper.CF_ShellExecute(BUY_URL)
        end

        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_Button(ctx, (validLicense) and 'Support development (Gumroad)##2' or 'Buy License through Gumroad') then
            openWebpage(BUY_URL2)
            --reaper.CF_ShellExecute(BUY_URL)
        end

        
        
        reaper.ImGui_End(ctx)
    end

    if not visible then 
        return validLicense
    end
    
    if not toolbarSet then 
        setToolbarState(true) 
        toolbarSet = true
    end
    reaper.atexit(exit)
    
    if open then 
        reaper.defer(loop) 
    end
end

loop()
