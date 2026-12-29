# Architecture 2

## Architectural Choices

### File Structure

I think: 
 - `katak.*module*.interface` as the public interface.
 - `katak.*module*.impl.*` for private internal module namespaces
 
I suspect the `*impl*` namespace fragment might have two advantages:
 - It might remind LLMs they shouldn't be requiring these ns.
 - It might make parsing & configuration easier for clj-kondo or clj-depend.

### Exception Handling (CLJ, CLJC, CLJS)

Expected invalid inputs & states raise exceptions that are caught within the module boundary, and then processed into a simple map with a type, this will look something like:

``` clojure
{:error :engine/invalid-move
 :description "..."
 :details {}}
```

The caller that receives this map from the interface then determines what to do based on this. Maybe instead of sending a description I'll build a CLJC file that maps error keys to descriptions.

Unexpected bugs are handled differently. When an unexpected bug causes an exception that is caught within the module, it gets thrown again, with the expectation that the caller will have an exception handler at the relevant unit of work that can log the function and take the next appropriate action. This simplifies logging in CLJC files, and it removes the need for error handling across every caller function.

#### Logging?

Not sure how I'll implement logging yet. It could be useful down the road to have a production app send me an email summary of bugs.

One open question: what about CLJC -> CLJS bugs? Do I send them over to the server to log?

#### Safeguarding Secrets

**Important Note:** ex-data & exception info can contain API keys, cookies, authorization headers. Need to develop a strategy around that

### CLJC Considerations

I need to do deeper research on footgun functions & data structures that diverge between runtimes.

### CLJS CLJ Boundary

 - EDN in transit! For simplicity & dev speed.

### Transitive Dependencies

I should check transitive dependencies occasionally and declare them explicitly so that I can spot and avoid conflicts & mismatches.

### Verification

#### Testing

Investigate how Malli can assist with property testing.
- mostly fuzzing, property tests, behavior tests, and e2e tests

#### Perf Benchmarking

Still need to weigh options!

#### Static Analysis
 - clj-kondo? 
 - clj-kondo + malli?
 - splint-linter?
 
#### Runtime Verification
 - malli?
 - exception architecture

## Open Questions

### How do I handle SQLite?

BEGIN IMMEDIATE for lock-upgrade errors?

