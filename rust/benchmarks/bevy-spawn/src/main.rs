use std::{
    collections::{BTreeMap, HashSet},
    env,
    error::Error,
    num::NonZeroUsize,
    thread::{self, ThreadId},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

use bevy_ecs::{batching::BatchingStrategy, prelude::*, schedule::SingleThreadedExecutor};
use bevy_tasks::{ComputeTaskPool, TaskPoolBuilder};
use iron_lion_uuid::{FieldValue, Format, Generator, Uuid};

const LAYOUT: &str = r#"{
  "spec_version": 1, "version": 8, "payload_bits": 122,
  "fields": [
    {"name":"created_at","kind":"time","bits":48,"offset":0,"epoch_ms":0},
    {"name":"tenant","kind":"value","bits":66,"offset":48},
    {"name":"sequence","kind":"counter","bits":8,"offset":114}
  ]
}"#;
const TENANT: FieldValue = FieldValue::Integer(7);

#[derive(Resource)]
struct Minting {
    generator: Generator,
    values: BTreeMap<String, FieldValue>,
}

#[derive(Component, Default)]
struct Spawned(Option<MintSample>);

struct MintSample {
    id: Uuid,
    call_time: Duration,
    wall_at_return: SystemTime,
    thread: ThreadId,
}

fn assign_ids(minting: Res<Minting>, mut spawned: Query<&mut Spawned, Added<Spawned>>) {
    spawned
        .par_iter_mut()
        .batching_strategy(BatchingStrategy::fixed(256))
        .for_each(|mut entity| {
            let start = Instant::now();
            let result = minting.generator.mint(&minting.values);
            let call_time = start.elapsed();
            let wall_at_return = SystemTime::now();
            entity.0 = Some(MintSample {
                id: result.expect("spawn ID must mint"),
                call_time,
                wall_at_return,
                thread: thread::current().id(),
            });
        });
}

fn run_burst(world: &mut World, schedule: &mut Schedule, entities: usize) -> Duration {
    let start = Instant::now();
    world
        .spawn_batch((0..entities).map(|_| Spawned::default()))
        .for_each(drop);
    schedule.run(world);
    start.elapsed()
}

fn report(
    world: &mut World,
    format: &Format,
    entities: usize,
    pool_workers: usize,
    elapsed: Duration,
) -> Result<(), Box<dyn Error>> {
    let mut ids = HashSet::with_capacity(entities);
    let mut threads = HashSet::new();
    let mut latencies = Vec::with_capacity(entities);
    let mut leads = Vec::with_capacity(entities);
    for entity in world.query::<&Spawned>().iter(world) {
        let sample = entity.0.as_ref().ok_or("spawned entity is missing an ID")?;
        if !ids.insert(sample.id) {
            return Err(format!("duplicate UUID: {}", sample.id).into());
        }
        let fields = format.decode(sample.id)?;
        if fields["tenant"] != TENANT {
            return Err("decoded tenant does not match the supplied value".into());
        }
        let FieldValue::Integer(encoded_ms) = fields["created_at"] else {
            return Err("decoded timestamp is not an integer".into());
        };
        let wall_ms = sample
            .wall_at_return
            .duration_since(UNIX_EPOCH)?
            .as_millis() as i128;
        leads.push((encoded_ms - wall_ms).max(0));
        latencies.push(sample.call_time.as_nanos());
        threads.insert(sample.thread);
    }
    if ids.len() != entities {
        return Err(format!("expected {entities} UUIDs, got {}", ids.len()).into());
    }
    latencies.sort_unstable();
    leads.sort_unstable();
    let rank = |percent: usize| (entities as u128 * percent as u128).div_ceil(100) as usize - 1;
    println!(
        "pool_workers={pool_workers} observed_threads={} entities={entities} unique_ids={} \
         burst_ms={:.3} ids_per_sec={:.0} mint_p50_ns={} mint_p95_ns={} mint_p99_ns={} \
         lead_p95_ms={} lead_max_ms={}",
        threads.len(),
        ids.len(),
        elapsed.as_secs_f64() * 1_000.0,
        entities as f64 / elapsed.as_secs_f64(),
        latencies[rank(50)],
        latencies[rank(95)],
        latencies[rank(99)],
        leads[rank(95)],
        leads[entities - 1],
    );
    Ok(())
}

fn parse_count(name: &str, input: &str) -> Result<usize, Box<dyn Error>> {
    input
        .parse::<NonZeroUsize>()
        .map(NonZeroUsize::get)
        .map_err(|_| format!("{name}: expected a positive integer, got {input:?}").into())
}

fn main() -> Result<(), Box<dyn Error>> {
    let args = env::args().skip(1).collect::<Vec<_>>();
    let [workers, entities] = args.as_slice() else {
        return Err("usage: ironlion-bevy-spawn <workers> <entities> (positive integers)".into());
    };
    let workers = parse_count("workers", workers)?;
    let entities = parse_count("entities", entities)?;
    let pool = ComputeTaskPool::get_or_init(|| TaskPoolBuilder::new().num_threads(workers).build());
    let format = Format::from_json(LAYOUT)?;
    let mut world = World::new();
    world.insert_resource(Minting {
        generator: Generator::new(format.clone())?,
        values: BTreeMap::from([("tenant".into(), TENANT)]),
    });
    let mut schedule = Schedule::default();
    // Only the query uses the pool; there are no independent systems to schedule.
    schedule
        .set_executor(SingleThreadedExecutor::default())
        .add_systems(assign_ids);

    run_burst(&mut world, &mut schedule, entities);
    let warmup_entities = world
        .query_filtered::<Entity, With<Spawned>>()
        .iter(&world)
        .collect::<Vec<_>>();
    for entity in warmup_entities {
        world.despawn(entity);
    }
    // Keep the warm pool/schedule but do not carry logical time into the measurement.
    world.resource_mut::<Minting>().generator = Generator::new(format.clone())?;
    let elapsed = run_burst(&mut world, &mut schedule, entities);
    report(&mut world, &format, entities, pool.thread_num(), elapsed)
}
