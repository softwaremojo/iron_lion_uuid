# IronLion

IronLion IDs are time-sortable UUIDv8s that encode facts about what they identify.

## Language

**Bit parity**:
Agreement between IronLion back ends on the exact UUID bits and decoded field values for the same format and canonical, fully resolved inputs, including the timestamp, counter and random values where present. This does not promise that back ends accept, reject or normalize noncanonical inputs in the same way.
_Avoid_: Identical behaviour, normalization parity

**Minting guarantees**:
The promises an IronLion back end makes about uniqueness and order when it chooses values for new IDs. These promises can differ between back ends without breaking **bit parity**.
