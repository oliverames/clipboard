//
//  FilterScript.swift
//  ClipboardKit
//
//  Runs a filter's JavaScript. A script gets the text and nothing else: JavaScriptCore on its own has no network and no files.
//

import Foundation
import JavaScriptCore

public enum FilterScript
{
    struct Failure: LocalizedError
    {
        var errorDescription: String?
    }

    /// Nobody waits longer than this for a copy, and the keyboard can't be used meanwhile.
    static let timeLimit = 0.5

    /// The body of a function that takes `text` and returns the new text.
    static func run(_ script: String, on text: String) throws -> String
    {
        let (context, function) = try self.compile(script)
        let result = function.call(withArguments: [text])

        if let exception = context.exception { throw Failure(errorDescription: self.message(for: exception)) }
        guard let result, !result.isUndefined, !result.isNull, let string = result.toString() else
        {
            throw Failure(errorDescription: NSLocalizedString("The script has to return the new text.", comment: ""))
        }

        // Turning the result into text can run more of the script.
        if let exception = context.exception { throw Failure(errorDescription: self.message(for: exception)) }
        return string
    }

    /// What's wrong with how the script is written, if anything. Doesn't run it.
    public static func syntaxError(in script: String) -> String?
    {
        do { _ = try self.compile(script); return nil }
        catch { return error.localizedDescription }
    }

    private static func compile(_ script: String) throws -> (JSContext, JSValue)
    {
        // Without a limit, a script that never ends would freeze the app.
        guard let context = JSContext(), let group = JSContextGetGroup(context.jsGlobalContextRef), let setTimeLimit = self.setTimeLimit else
        {
            throw Failure(errorDescription: NSLocalizedString("Scripts can't run on this version of iOS.", comment: ""))
        }
        setTimeLimit(group, self.timeLimit, nil, nil)

        // On a line of its own, so that a comment at the end doesn't hide the bracket.
        let function = context.evaluateScript("(function(text) {\n\(script)\n})")
        if let exception = context.exception { throw Failure(errorDescription: self.message(for: exception)) }
        guard let function, function.isObject else { throw Failure(errorDescription: nil) }
        return (context, function)
    }

    private static func message(for exception: JSValue) -> String
    {
        let message = exception.toString() ?? ""
        return message.contains("terminated") ? NSLocalizedString("The script took too long.", comment: "") : message
    }

    private typealias SetTimeLimit = @convention(c) (JSContextGroupRef, Double, (@convention(c) (JSContextRef, UnsafeMutableRawPointer?) -> Bool)?, UnsafeMutableRawPointer?) -> Void

    /// Not in the public headers.
    private static let setTimeLimit = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit").map { unsafeBitCast($0, to: SetTimeLimit.self) }
}
